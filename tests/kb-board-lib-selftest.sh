#!/usr/bin/env bash
# kb-board-lib-selftest.sh — deterministic, network-free unit checks for the config-resolution
# helpers in `bin/_kb-board-lib.sh` (kb_resolve_env / kb_load_host_env / kb_board_env_for /
# kb_board_env_get / kb_read_token). The lib is freely sourceable (no main), so these drive
# the real functions against synthetic env files under a scratch HOME. Matches the toolkit's
# selftest-CI convention (no bats/shunit2; a runnable script CI invokes).
#
# The token LADDER is the thing under test: a board env's KBCARD_TOKEN_FILE > the host env's >
# an ambient one > the coord credential store's `[kanban] api_token_file` pointer. It regressed
# silently once (#4325) because the first three are a property of source ORDER that nothing
# exercised. There is no DEFAULT rung: card#7245 removed the baked ~/.kanban-dev-token, so
# "nobody declared one and no store points at one" is a REFUSAL, and that refusal is asserted
# beside a witness that a declared path still resolves — an rc-only assertion here would be
# satisfied by a resolver that had stopped resolving anything at all. The fourth rung
# (card#7316) is a DISCOVERY rather than a declaration, so its section asserts both halves that
# a discovery has to satisfy: a seat that has a store pointer resolves through it, and a seat
# that has none behaves exactly as it did before the rung existed.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
LIB="$HERE/../bin/_kb-board-lib.sh"
_need -r "$LIB"
# shellcheck source=/dev/null
source "$LIB"
KB_PROG="kb-board-lib-selftest"

# Scratch HOME so no real ~/.kanban-* file can influence (or be influenced by) a result.
_mktmp_scratch --home
export KANBAN_HOST_ENV="$TMP/.kanban-host.env"

printf 'board-token\n'   > "$TMP/board.token"
printf 'host-token\n'    > "$TMP/host.token"
printf 'ambient-token\n' > "$TMP/ambient.token"
printf 'default-token\n' > "$TMP/.kanban-dev-token"
printf 'spaced-token\n'  > "$TMP/tok with space.token"

# reset_env: drop every var the resolvers read or publish, so each case starts from a known
# state — these functions communicate through globals and a leaked one would fake a pass.
reset_env() {
    unset KBCARD_API KBCARD_TOKEN_FILE KB_API KB_BOARD_ID KB_TOKEN KB_TOKEN_FILE \
          KB_BOARD_ENV KB_HOST_TOKEN_FILE KANBAN_EXPECTED_HOST COORD_CREDENTIALS
    # The lib snapshots the KB_BOARD_ID this process inherited at SOURCE time, so an operator
    # shell that exported one would otherwise put its value into every case below.
    _KB_INHERITED_BOARD_ID=""
    : > "$KANBAN_HOST_ENV"
    # COORD_CREDENTIALS and the scratch store go with them (card#7316). The token ladder now
    # ends in a DISCOVERY — the coord credential store's `[kanban] api_token_file` — so an
    # operator shell exporting COORD_CREDENTIALS would point these cases at a REAL store, and a
    # store fixture written by one case would still be standing under the next. The scratch
    # HOME already makes the DEFAULT store path absent; this makes the override absent too.
    rm -rf "$TMP/.config/coord"
    # Every case below resolves an api base on kanban.test, and the api-host preflight
    # (card#7245) refuses a host nobody declared — so the baseline fixture declares it. The
    # preflight's OWN section re-points and unsets it deliberately; nothing else here should
    # be measuring that guard by accident.
    export KANBAN_EXPECTED_HOST="kanban.test"
}

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — the token ladder (board > host > ambient; no default) =="

# 1. board env's KBCARD_TOKEN_FILE wins over the host's — the case v0.8.2 regressed.
reset_env
{ echo 'export KBCARD_API="https://kanban.test/api/v3"'; echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-x-board.env"
kb_resolve_env "$TMP/.kanban-x-board.env"; rc=$?
eq "board KBCARD_TOKEN_FILE wins over host (rc)" "0" "$rc"
eq "board KBCARD_TOKEN_FILE wins over host"      "$TMP/board.token" "${KB_TOKEN_FILE:-}"
eq "  and publishes KB_BOARD_ID"                 "42" "${KB_BOARD_ID:-}"
eq "  and publishes KB_BOARD_ENV"                "$TMP/.kanban-x-board.env" "${KB_BOARD_ENV:-}"

# 2. host's wins when the board env sets none.
reset_env
{ echo 'export KBCARD_API="https://kanban.test/api/v3"'; echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
kb_resolve_env "$TMP/.kanban-x-board.env"
eq "host KBCARD_TOKEN_FILE used when board sets none" "$TMP/host.token" "${KB_TOKEN_FILE:-}"

# 3. an ambient one is used when neither config sets one (the tier below host).
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
export KBCARD_TOKEN_FILE="$TMP/ambient.token"
kb_resolve_env "$TMP/.kanban-x-board.env"
eq "ambient KBCARD_TOKEN_FILE used when no config sets one" "$TMP/ambient.token" "${KB_TOKEN_FILE:-}"

# 4. host BEATS ambient (source order) — not the reverse.
reset_env
{ echo 'export KBCARD_API="https://kanban.test/api/v3"'; echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
export KBCARD_TOKEN_FILE="$TMP/ambient.token"
kb_resolve_env "$TMP/.kanban-x-board.env"
eq "host KBCARD_TOKEN_FILE beats an ambient one" "$TMP/host.token" "${KB_TOKEN_FILE:-}"

# 5. NOTHING declares one ⇒ rc 7, and no token file is published. There is no ~/.kanban-dev-token
# rung any more (card#7245) — and this box HAS that file (it is written at the top of this
# script), so the assertion is about the resolver's behaviour, not about the file's absence.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
# ⛔ THE SENTINEL IS WHAT MAKES THE NEXT ASSERTION A MEASUREMENT. reset_env above UNSETS
# KB_TOKEN_FILE, so "it is empty afterwards" was true before kb_resolve_env was even called —
# the line passed against a resolver that had never touched the variable, and mutation 11
# redded the same claim at :160 and :234 while leaving this one green. Seeding a value that
# only the function under test can remove turns it into the check it was written to be: the
# "CLEARED FIRST" arm of kb_resolve_env is what has to run for this to pass.
KB_TOKEN_FILE="$TMP/STALE-FROM-A-PREVIOUS-RESOLVE.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "no declared token file is rc 7, not a default"   "7" "$rc"
eq "  and KB_TOKEN_FILE is not published"            ""  "${KB_TOKEN_FILE:-}"
eq "  even though ~/.kanban-dev-token EXISTS (control)" "true" \
   "$([[ -r "$TMP/.kanban-dev-token" ]] && echo true || echo false)"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  the refusal names the file to edit"            "true" "$(has "$TMP/.kanban-x-board.env" "$msg")"
eq "  the refusal names the line to add"             "true" "$(has 'export KBCARD_TOKEN_FILE=' "$msg")"
# WITNESS for the two absence assertions above: the very same fixture, with one declaration
# added, resolves. Without this, a kb_resolve_env that had stopped working entirely would
# satisfy every line in this block.
echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\"" >> "$TMP/.kanban-x-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" || rc=$?
eq "  …and the SAME fixture resolves once one is declared (witness)" "0" "$rc"
eq "  …to the declared path"                         "$TMP/board.token" "${KB_TOKEN_FILE:-}"

# ---------------------------------------------------------------------------
echo "== kb_declared_token_file — the coord-store rung (card#7316: DISCOVERED, pointer-only) =="

# WHAT THIS SECTION IS FOR. The rung is a fourth tier under the three above, and it is a
# DISCOVERY rather than a declaration — so two properties have to hold at once and neither
# implies the other: a seat that HAS a store pointer must resolve through it, and a seat that
# has NONE must behave exactly as it did before the tier existed. The precedence assertions
# are written so that MOVING the rung up the ladder reds them: each one puts a live, resolvable
# store fixture underneath a declaration and asserts the DECLARATION is what came out, and each
# is paired with a control that removes only the declaration and watches the same fixture
# resolve — without that control, "the declaration won" would also pass against a rung that
# never worked at all.
#
# ⛔ NO STORE VALUE IS EVER ASSERTED BY VALUE. The fixtures below include a token-shaped string
# in the two slots an operator really mis-pastes into; the assertions are that the refusal does
# NOT carry it and DOES carry the coordinate plus a `sha256:` fingerprint. A secret-shaped
# string in a test file is not a secret, but the assertion has to be written the way the
# production rule reads or it certifies nothing about that rule.

mk_store() {   # <path> <line>… — write a credential-store fixture, creating its directory
    local f="$1"; shift
    mkdir -p "$(dirname "$f")"
    printf '%s\n' "$@" > "$f"
}
# The board env every case in this section resolves; the host env declares only the api base,
# so nothing but the store can supply a token unless a case adds one.
mk_bare_board() {
    echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
    echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
}
printf 'coord-store-token\n' > "$TMP/store.token"
STORE_TOKEN_LEN=17          # length of the fixture's CONTENT — the witness is a length, never a value
DEFAULT_STORE="$TMP/.config/coord/credentials.ini"
PASTED='ghp_NOTAREALTOKEN000000000000000000000000'

# 1. THE DEFAULT STORE PATH is discovered — no COORD_CREDENTIALS needed.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "store pointer at the default path resolves (rc)" "0" "$rc"
eq "  …to the file the pointer names"                "$TMP/store.token" "${KB_TOKEN_FILE:-}"
# ⛔ THE LENGTH IS TAKEN ONLY ON A SUCCESSFUL READ. `${#KB_TOKEN}` on the failing path is an
# UNBOUND VARIABLE under this file's `set -u`, which aborts the whole script — so a regression
# in the rung would have killed the suite HERE and left every later case, including the
# no-store regression check, unrun and reported as nothing rather than as red. Measured: it
# did exactly that on the first mutation pass.
tok_len=0; kb_read_token "${KB_TOKEN_FILE:-}" 2>/dev/null && tok_len="${#KB_TOKEN}"
eq "  …and that file is the one holding the token (length witness, never the value)" \
   "$STORE_TOKEN_LEN" "$tok_len"

# 2. $COORD_CREDENTIALS overrides the default path — same rule the framework's resolver holds.
reset_env
mk_bare_board
mk_store "$TMP/elsewhere.ini" '[kanban]' "api_token_file = $TMP/store.token"
export COORD_CREDENTIALS="$TMP/elsewhere.ini"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "COORD_CREDENTIALS names the store (rc)"          "0" "$rc"
eq "  …and its pointer is what resolved"             "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 3. ⭐ THE REGRESSION THAT MATTERS: no store at all ⇒ byte-for-byte today's behaviour.
# Every existing seat is this case, so it asserts the rc, the unpublished path AND the two
# sentences of the refusal — a rung that had started answering on a box with no store would
# change one of them.
reset_env
mk_bare_board
KB_TOKEN_FILE="$TMP/STALE-FROM-A-PREVIOUS-RESOLVE.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "no store, nothing declared → still rc 7"         "7" "$rc"
eq "  and KB_TOKEN_FILE is still not published"      ""  "${KB_TOKEN_FILE:-}"
eq "  (control: the store file really is absent)"    "false" \
   "$([[ -e "$DEFAULT_STORE" ]] && echo true || echo false)"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  the refusal still names the file to edit"      "true" "$(has "$TMP/.kanban-x-board.env" "$msg")"
eq "  the refusal still names the line to add"       "true" "$(has 'export KBCARD_TOKEN_FILE=' "$msg")"
eq "  the refusal still says none is declared"       "true" "$(has 'no token file is declared' "$msg")"
eq "  and it says NOTHING about a credential store"  "false" "$(has 'coord' "$msg")"

# 4. PRECEDENCE — a DECLARATION beats the discovery, at every one of the three declared tiers.
# Each case has a live store fixture in place; the control under it removes only the
# declaration and watches that same fixture resolve.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\"" >> "$TMP/.kanban-x-board.env"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "a BOARD env's declaration beats the store"       "$TMP/board.token" "${KB_TOKEN_FILE:-}"

reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\"" >> "$KANBAN_HOST_ENV"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "the HOST env's declaration beats the store"      "$TMP/host.token" "${KB_TOKEN_FILE:-}"

reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
export KBCARD_TOKEN_FILE="$TMP/ambient.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "an AMBIENT declaration beats the store"          "$TMP/ambient.token" "${KB_TOKEN_FILE:-}"

# CONTROL for all three: the fixture they were declared over is genuinely resolvable, so the
# three assertions above measured precedence and not a dead rung.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "  (control: with the declarations removed, that same store resolves)" \
   "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 5. POINTER-ONLY — an INLINE [kanban] api_token is refused, and the refusal is the migration
# prompt. The value must not appear in it; the coordinate and the pointer spelling must.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token = $PASTED"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "an inline api_token does NOT resolve (rc 7)"     "7" "$rc"
eq "  and publishes no token file"                   ""  "${KB_TOKEN_FILE:-}"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  the refusal names the pointer form"            "true" "$(has 'api_token_file = <path>' "$msg")"
eq "  the refusal does NOT echo the inline value"    "false" "$(has "$PASTED" "$msg")"
eq "  and is the ONE message: nothing says none is declared" "1|false" \
   "$(grep -c . <<<"$msg")|$(has 'no token file is declared' "$msg")"
# …AND THE INLINE BRANCH IS WHAT REFUSED IT, not the credential-shape guard one layer down.
# The value above is token-shaped, so BOTH guards would refuse it and the rc alone cannot say
# which fired (measured: a mutant that let the inline value through as a pointer still ended in
# rc 7, caught only by the message). A value no guard but this one recognises pins it.
mk_store "$DEFAULT_STORE" '[kanban]' 'api_token = short1'
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "  an inline value NOTHING else would flag is still refused" "7" "$rc"

# WITNESS: the same store, same box, with the inline value replaced by a pointer — so the two
# absence assertions above are about the inline FORM and not about a store that never parsed.
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "  …while the pointer form in the SAME slot resolves (witness)" \
   "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 6. INLINE **and** POINTER — refused, because the framework's own resolver prefers the inline
# value, so honouring the pointer here would send a different credential than the framework does.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token = $PASTED" "api_token_file = $TMP/store.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "inline + pointer → refused, not resolved"        "7" "$rc"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  and says why the pointer was not taken"        "true" "$(has 'prefers the INLINE value' "$msg")"
eq "  still without echoing the inline value"        "false" "$(has "$PASTED" "$msg")"

# 7. A TOKEN PASTED INTO THE POINTER SLOT is refused HERE — the leak this rung would otherwise
# open, because a resolved KB_TOKEN_FILE is named verbatim by callers' own failure messages.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $PASTED"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "a credential-shaped pointer is refused (rc 7)"   "7" "$rc"
eq "  and is never published as a token file path"   ""  "${KB_TOKEN_FILE:-}"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  the refusal does NOT echo it"                  "false" "$(has "$PASTED" "$msg")"
eq "  the refusal fingerprints it instead"           "true" "$(has 'sha256:' "$msg")"
eq "  and names the store coordinate"                "true" "$(has '[kanban] api_token_file' "$msg")"
eq "  and is the ONE message"                        "1"    "$(grep -c . <<<"$msg")"
# CONTROL: an ordinary path through the very same code path is NOT flagged — the guard
# discriminates rather than refusing everything.
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "  (control: an ordinary path is not mistaken for one)" "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 8. `~` and `$HOME` in the pointer are expanded — and NOT by eval.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' 'api_token_file = ~/store.token'
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "a leading ~ is expanded"                         "$TMP/store.token" "${KB_TOKEN_FILE:-}"
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' 'api_token_file = $HOME/store.token'
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "a leading \$HOME is expanded"                    "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 9. A pointer at a MISSING file is rc 5 (unreadable), NOT rc 7 (undeclared). A source that is
# SET but broken must be reported as broken, never degraded into "nobody declared one".
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/absent.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "a pointer at a missing file is rc 5, not rc 7"   "5" "$rc"
eq "  and the path it names is the pointer's"        "$TMP/absent.token" "${KB_TOKEN_FILE:-}"

# 10. Shapes that declare NOTHING for this rung — each must fall through to the refusal, and
# each is a shape a real store carries. `[kanban]` shipped as a COMMENTED TEMPLATE is the
# common one; a pointer in another section must not be read as kanban's.
for shape in commented other_section empty_value; do
    reset_env
    mk_bare_board
    case "$shape" in
        commented)    mk_store "$DEFAULT_STORE" '[kanban]' "# api_token_file = $TMP/store.token" ;;
        other_section) mk_store "$DEFAULT_STORE" '[github]' "api_token_file = $TMP/store.token" ;;
        empty_value)  mk_store "$DEFAULT_STORE" '[kanban]' 'api_token_file =' ;;
    esac
    rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
    eq "store shape '$shape' declares nothing → rc 7" "7" "$rc"
done

# 10b. A COMMENT NEITHER OPENS, CLOSES NOR FILLS A SLOT — asserted as a PROPERTY, with its
# limit stated, because mutation showed the obvious version of this check was a decoration.
#
# ⛔ NO FIXTURE HERE KILLS THE PARSER'S `#`/`;` SKIP, and that is a measurement rather than an
# oversight: a mutant that DELETED the skip left this whole section green. The reason is that
# the marker stays glued to the first token — a commented line's key trims to
# `# api_token_file`, which matches no key, and its first character is not `[`, so it can open
# no section either. The skip is therefore the INTENTIONAL handling of an input class this
# store is mostly made of, not the only thing standing between a comment and a match.
#
# What these two cases DO pin is the property itself, in both directions, against a future
# parse change that strips the marker: a bracketed comment (this store's comments
# cross-reference sections by name) must not close the section a pointer is in, and must not
# open one — the second direction being the wrong-token outcome, where another section's key is
# handed over as kanban's.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' '# resolution rides [git-credential-map] below' \
    "api_token_file = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "a bracketed COMMENT does not close the section" "$TMP/store.token" "${KB_TOKEN_FILE:-}"

reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[github]' '# the [kanban] section below holds the board token' \
    "api_token_file = $TMP/board.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "a bracketed COMMENT does not OPEN one either (rc 7)" "7" "$rc"
eq "  so another section's key is never taken as kanban's" "" "${KB_TOKEN_FILE:-}"

# 11. Two shapes where GUESSING would hand out a token, so the rung refuses instead: the key
# declared twice (a store the framework's own parser rejects outright), and a pointer holding
# one of the two escapes whose meaning changed when the framework stopped %-interpolating.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token" "api_token_file = $TMP/board.token"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "a duplicated api_token_file is refused, not picked" "7" "$rc"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  and says it will not guess"                    "true" "$(has 'declared more than once' "$msg")"
eq "  and that is the ONE message"                   "1"    "$(grep -c . <<<"$msg")"

reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' 'api_token_file = /tmp/a%%b/store.token'
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "an ambiguous %%-escape in the pointer is refused" "7" "$rc"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  with the ONE message that says why"            "1|true" "$(grep -c . <<<"$msg")|$(has 'spell it literally' "$msg")"

# 12. Key case: an exact match wins, and a case-folded key still resolves — the framework's
# resolver folds, so a store spelling that works there must not silently fail here.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "API_TOKEN_FILE = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "a case-folded key resolves"                      "$TMP/store.token" "${KB_TOKEN_FILE:-}"
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "API_TOKEN_FILE = $TMP/board.token" "api_token_file = $TMP/store.token"
kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || true
eq "an EXACT key beats a case-folded one"            "$TMP/store.token" "${KB_TOKEN_FILE:-}"

# 13. A store that EXISTS but cannot be READ is a fault, not an absence: the refusal still
# fires, and the operator is told the store was not consulted rather than left believing the
# credential they configured was ignored for no reason.
reset_env
mk_bare_board
mk_store "$DEFAULT_STORE" '[kanban]' "api_token_file = $TMP/store.token"
chmod 000 "$DEFAULT_STORE"
if [[ -r "$DEFAULT_STORE" ]]; then
    # Running as root (or on a filesystem that ignores the mode): the state this asserts cannot
    # be produced here, so say so rather than print a pass nothing measured.
    printf '  --   SKIPPED unreadable-store arm — chmod 000 is still readable by this user\n'
else
    rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
    eq "an unreadable store does not resolve (rc 7)"  "7" "$rc"
    msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
    eq "  and says the store was not consulted"       "true" "$(has 'is not readable' "$msg")"
    eq "  and that is the ONE message"                "1|false" \
       "$(grep -c . <<<"$msg")|$(has 'no token file is declared' "$msg")"
    chmod 600 "$DEFAULT_STORE"; chmod 000 "${DEFAULT_STORE%/*}"
    rc=0; msg="$(kb_coord_store_token_file 2>&1)" || rc=$?
    chmod 700 "${DEFAULT_STORE%/*}"
    eq "a store in a folder that may not be searched: rc 2, not absent" "2|true" "$rc|$(has 'may not be searched' "$msg")"
fi
chmod 600 "$DEFAULT_STORE"
rc=0; msg="$(COORD_CREDENTIALS="$TMP" kb_coord_store_token_file 2>&1)" || rc=$?
eq "COORD_CREDENTIALS naming a folder: rc 2, and says so" "2|true" "$rc|$(has "$TMP is a folder" "$msg")"
rc=0; msg="$(COORD_CREDENTIALS="$TMP" kb_declared_token_file x "" 2>&1)" || rc=$?
eq "  and nothing says none is declared"             "1|false" "$rc|$(has 'no token file is declared' "$msg")"
reset_env

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — the api-host preflight (card#7245) =="

# The board and host envs are FINE in every case below; the only thing that moves is which
# host has been declared. rc 6 is reached before the token file is even located.
mk_ok_env() {
    reset_env
    { echo "export KBCARD_API=\"$1\""
      echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
    echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
}

mk_ok_env "https://kanban.test/api/v3"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" || rc=$?
eq "the declared host resolves (positive control)"   "0" "$rc"

mk_ok_env "https://board.kanban.test/api/v3"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" || rc=$?
eq "a subdomain of the declared host resolves"       "0" "$rc"

mk_ok_env "http://kanban.test/api/v3"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" || rc=$?
eq "http on the declared host resolves — the predicate is the HOST, not the scheme" "0" "$rc"

# The rc-6 arm returns BEFORE the token file is located, so this is the arm where a stale
# global is possible at all: a resolve that succeeded earlier in this shell has left one.
# Populated first, on purpose — without that the "no token file was even located" assertion
# below is satisfied by a variable that was already empty and measures nothing.
mk_ok_env "https://kanban.test/api/v3"
kb_resolve_env "$TMP/.kanban-x-board.env"
eq "  (a prior resolve populated the global — control)" "$TMP/host.token" "${KB_TOKEN_FILE:-}"
export KANBAN_EXPECTED_HOST="kanban.test"
# The successful resolve above RESTORED its api base into this shell, and an ambient
# KBCARD_API beats the host env's — so it has to go, or the next resolve re-reads the host
# this case is trying to move away from.
unset KBCARD_API
{ echo 'export KBCARD_API="https://kanban.example.invalid/api/v3"'
  echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "an undeclared host is rc 6"                      "6" "$rc"
eq "  and no token file was even located"            ""  "${KB_TOKEN_FILE:-}"
msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" 2>&1 >/dev/null || true)"
eq "  the refusal names the host it refused"         "true" "$(has 'kanban.example.invalid' "$msg")"
eq "  and names the file that points there"          "true" "$(has 'KBCARD_API' "$msg")"

# THE ARM THAT WOULD HAVE CAUGHT THE INCIDENT: the 00:42 write replaced ~/.kanban-host.env
# wholesale, which deleted KANBAN_EXPECTED_HOST along with everything else. A guard that only
# fired on "declared AND mismatched" would have been silent through exactly that write.
mk_ok_env "https://kanban.test/api/v3"
unset KANBAN_EXPECTED_HOST
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "NOTHING declared is rc 6 too — no host is recognised" "6" "$rc"
export KANBAN_EXPECTED_HOST=""
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "an EMPTY declaration is rc 6 as well"            "6" "$rc"

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — KBCARD_API is host-only =="

# A board env that sets KBCARD_API is REFUSED (rc 4), not silently honored.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo 'export KBCARD_API="https://board-set.test/api/v3"'; } > "$TMP/.kanban-api-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-api-board.env" 2>/dev/null || rc=$?
eq "board-env KBCARD_API is refused" "4" "$rc"

# The refusal must be LOUD — a silent rc is what an operator never sees.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo 'export KBCARD_API="https://board-set.test/api/v3"'; } > "$TMP/.kanban-api-board.env"
msg="$(kb_resolve_env "$TMP/.kanban-api-board.env" 2>&1 >/dev/null || true)"
case "$msg" in
    *"board-independent"*"$TMP/.kanban-api-board.env"*) ok "refusal names the offending file on stderr" ;;
    *) bad "refusal message missing/unhelpful: '$msg'" ;;
esac

# An ambient KBCARD_API still beats the host's (and does NOT trip the board-env refusal).
# The declared host is the AMBIENT one here, because that is the base this resolve ends up
# using — the api-host preflight judges what was resolved, not what the host env said.
reset_env
{ echo 'export KBCARD_API="https://host.test/api/v3"'
  echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""; } > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
export KBCARD_API="https://ambient.test/api/v3"
export KANBAN_EXPECTED_HOST="ambient.test"
kb_resolve_env "$TMP/.kanban-x-board.env"
eq "ambient KBCARD_API beats the host's" "https://ambient.test/api/v3" "${KB_API:-}"

# KBCARD_API must be restored in the caller's env — the probe unsets it internally, and a
# caller (or a child process) left with it missing would be a silent side effect.
eq "KBCARD_API restored in the caller's env after resolve" "https://ambient.test/api/v3" "${KBCARD_API:-}"

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — no cross-call leak (sourcing mutates the caller's shell) =="
# Resolving board A then board B in ONE shell: B declares no token, so it must NOT come away
# with A's. kb_resolve_env sources into the caller, so without an explicit restore A's value
# would still be sitting there as B's "ambient" tier. Since card#7245 the outcome is a
# refusal rather than a fall to a default — same property, one fewer place to land.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=1'; echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-one-board.env"
echo 'KB_BOARD_ID=2' > "$TMP/.kanban-two-board.env"   # sets NO token
kb_resolve_env "$TMP/.kanban-one-board.env"
eq "board A resolves to its own token"          "$TMP/board.token"       "${KB_TOKEN_FILE:-}"
rc=0; kb_resolve_env "$TMP/.kanban-two-board.env" 2>/dev/null || rc=$?
eq "board B (declares none) refuses"                "7" "$rc"
eq "  and does NOT come away with A's token"        "" "${KB_TOKEN_FILE:-}"
# The stronger form of the same property, and the one a stale GLOBAL would break: A's value
# is in KB_TOKEN_FILE when B's resolve starts, so "empty" above is only meaningful because
# a failed resolve CLEARS what it did not resolve. Asserted against A's actual path.
kb_resolve_env "$TMP/.kanban-one-board.env"
eq "  (A resolved again, so the global is populated — control)" "$TMP/board.token" "${KB_TOKEN_FILE:-}"
rc=0; kb_resolve_env "$TMP/.kanban-two-board.env" 2>/dev/null || rc=$?
eq "  a REFUSED resolve leaves no stale credential path behind" "" "${KB_TOKEN_FILE:-}"
eq "  …and no stale board env either"                          "" "${KB_BOARD_ENV:-}"

# ...and the ambient tier still works after a resolve has run.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
export KBCARD_TOKEN_FILE="$TMP/ambient.token"
kb_resolve_env "$TMP/.kanban-one-board.env"   # board A: sets its own
kb_resolve_env "$TMP/.kanban-two-board.env"   # board B: none -> must fall to AMBIENT, not A's
eq "board B falls through to the ambient token, not A's" "$TMP/ambient.token" "${KB_TOKEN_FILE:-}"
eq "ambient KBCARD_TOKEN_FILE restored in the caller's env" "$TMP/ambient.token" "${KBCARD_TOKEN_FILE:-}"

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — KB_BOARD_ID has ONE source, the board env (card#10385) =="
# An inherited KB_BOARD_ID used to be a silent, partial tier: it lost to a board env that set
# one, and won over one that did not while that env still supplied the stage ids. Each leg sets
# the lib's inherited snapshot the way sourcing it under an exported id does (the source-time
# capture itself is the last leg); the process-level legs in kbcard-board-selftest drive the same
# rule through the bin.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'export KB_BOARD_ID=5'; echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-five-board.env"
echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\"" > "$TMP/.kanban-noid-board.env"   # declares NO id

export KB_BOARD_ID=13; _KB_INHERITED_BOARD_ID=13
rc=0; kb_resolve_env "$TMP/.kanban-five-board.env" 2>"$TMP/w" || rc=$?
eq "inherited 13, env declares 5 → resolves (rc)"          "0" "$rc"
eq "  …to the board env's id"                              "5" "${KB_BOARD_ID:-}"
eq "  …and SAYS it ignored the inherited one"              "true" "$(has 'ignoring the inherited KB_BOARD_ID=13' "$(cat "$TMP/w")")"
eq "  …naming the board env and the id it declares"        "true" "$(has "$TMP/.kanban-five-board.env declares (KB_BOARD_ID=5)" "$(cat "$TMP/w")")"

export KB_BOARD_ID=13; _KB_INHERITED_BOARD_ID=13
rc=0; kb_resolve_env "$TMP/.kanban-noid-board.env" 2>"$TMP/w" || rc=$?
eq "inherited 13, env declares NONE → the id is EMPTY, not the inherited one" "0|" "$rc|${KB_BOARD_ID:-}"
eq "  …and the line says the env declares none"            "true" "$(has 'declares (KB_BOARD_ID=<none>)' "$(cat "$TMP/w")")"

reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
export KB_BOARD_ID=5; _KB_INHERITED_BOARD_ID=5
kb_resolve_env "$TMP/.kanban-five-board.env" 2>"$TMP/w"
eq "inherited id EQUAL to the env's → no line (a shell that sourced this env)" "5|" "${KB_BOARD_ID:-}|$(cat "$TMP/w")"

reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
kb_resolve_env "$TMP/.kanban-five-board.env" 2>"$TMP/w"
eq "nothing inherited → the env's id, and no line"          "5|" "${KB_BOARD_ID:-}|$(cat "$TMP/w")"
# Cross-call: the id published by one resolve is not "inherited" by the next — board five's 5
# must neither leak into noid nor be reported as something the caller exported.
kb_resolve_env "$TMP/.kanban-noid-board.env" 2>"$TMP/w"
eq "a SECOND resolve does not inherit the first's id"       "" "${KB_BOARD_ID:-}"
eq "  …and does not warn about the lib's own output"        "" "$(cat "$TMP/w")"

# The snapshot is taken when the lib is SOURCED, from the process environment.
eq "the lib captures an exported KB_BOARD_ID at source time" "13" \
   "$(KB_BOARD_ID=13 bash -c 'source "$1"; printf %s "$_KB_INHERITED_BOARD_ID"' _ "$LIB")"
reset_env

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — EVERY per-board key has ONE source, the board env (card#10858) =="
# The KB_BOARD_ID ruling above, applied to the rest of the board env's own namespace. Board envs
# EXPORT their keys, so a shell that sourced board A's env carries A's stage / type / seat /
# swimlane / custom-field ids into a run against board B — where `--column done` resolved A's
# KB_STAGE_DONE on a board whose env declares no such column. Each leaked key below is one the
# board env does NOT declare, and each must be GONE after the resolve, not merely outranked.
reset_env
# shellcheck disable=SC2086
unset ${!KB_STAGE_@} ${!KB_TYPE_@} ${!KB_USER_@} ${!KB_SWIMLANE_@} ${!KB_CF_@} ${!KB_A1_@} KB_WORKFLOW_ID KB_TYPING_MODE KB_MINT_BAR KB_TITLE_BAR KB_TWIN_BOARDS
# A board key set in the HOST env is cleared too: the host env is sourced before the unset, so
# it cannot supply a per-board id either.
{ echo 'export KBCARD_API="https://kanban.test/api/v3"'; echo 'export KB_STAGE_HOSTLEAK=1'; } > "$KANBAN_HOST_ENV"
{ echo 'export KB_BOARD_ID=5'; echo 'export KB_STAGE_BACKLOG=48'; echo 'export KB_TYPE_FR=7'
  echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-five-board.env"
export KB_STAGE_DONE=999 KB_STAGE_BACKLOG=1 KB_TYPE_BUG=998 KB_TYPE_FR=2 KB_USER_GHOST=31 \
       KB_SWIMLANE_9=ghost KB_CF_ORIGIN=997 KB_A1_STAGE=61 KB_WORKFLOW_ID=996 KB_TYPING_MODE=tags KB_MINT_BAR=off KB_TITLE_BAR=off \
       KB_TWIN_BOARDS=elsewhere
# The control population: ambient KB_* knobs, which must survive. DERIVED, not listed: every KB_*
# name a tool under bin/ or hooks/ reads (outside a comment), minus the board-key namespace
# kb_board_keys_unset owns, minus the names the lib itself assigns (its outputs, which a resolve
# may legitimately rewrite). A knob a tool starts reading tomorrow joins this set with no edit.
_ambient_knobs() {
    local read_ asg
    read_="$(cat "$HERE"/../bin/* "$HERE"/../hooks/* 2>/dev/null | command grep -vE '^[[:space:]]*#' \
             | command grep -oE '\$\{?!?KB_[A-Z][A-Z0-9_]*' | sed -E 's/^\$\{?!?//' | LC_ALL=C sort -u)"
    asg="$(command grep -vE '^[[:space:]]*#' "$LIB" | command grep -oE '(^|[^A-Za-z0-9_$])KB_[A-Z][A-Z0-9_]*\+?=' \
             | sed -E 's/^[^K]*//; s/\+?=$//' | LC_ALL=C sort -u)"
    LC_ALL=C comm -23 <(printf '%s\n' "$read_") <(printf '%s\n' "$asg") \
        | command grep -vE '^KB_(STAGE|TYPE|USER|SWIMLANE|CF|A1)_|^KB_(BOARD_ID|WORKFLOW_ID|TYPING_MODE|MINT_BAR|TITLE_BAR|TWIN_BOARDS)$'
}
AMBIENT="$(_ambient_knobs)"
# The derivation must discriminate: it holds a knob a tool is known to read, and no board key.
eq "the derived ambient set holds a known knob (KB_HELD_CREATE_MAX_AGE, read by kbcard)" "true" \
   "$(command grep -qx KB_HELD_CREATE_MAX_AGE <<<"$AMBIENT" && echo true || echo false)"
eq "  …and no board-env key (control on the subtraction)" "" \
   "$(command grep -E '^KB_(STAGE|TYPE|A1|BOARD_ID)' <<<"$AMBIENT")"
# Snapshot what this file itself set (KB_PROG is one), so the leg restores rather than unsets it.
AMBIENT_WAS="$(for v in $AMBIENT; do [[ -z "${!v+set}" ]] || declare -p "$v"; done)"
for v in $AMBIENT; do export "$v=ambient-$v"; done
rc=0; kb_resolve_env "$TMP/.kanban-five-board.env" 2>/dev/null || rc=$?
eq "caller-exported board keys the env does not declare → still resolves (rc)" "0" "$rc"
LEAKED=""
for v in KB_STAGE_DONE KB_TYPE_BUG KB_USER_GHOST KB_SWIMLANE_9 KB_CF_ORIGIN KB_A1_STAGE KB_WORKFLOW_ID KB_TYPING_MODE KB_MINT_BAR KB_TITLE_BAR KB_TWIN_BOARDS; do
    [[ -z "${!v+set}" ]] || LEAKED+="$v "
done
eq "  …and NONE of them survives into the resolved board (stage, type, seat, swimlane, custom field, dl-a1 throwaway, workflow, typing mode, filing-bar and title-rule opt-outs, twin boards)" "" "$LEAKED"
eq "  …nor does a board key set in the HOST env (KB_STAGE_HOSTLEAK)" "unset" "${KB_STAGE_HOSTLEAK-unset}"
eq "  …while the board env's OWN value wins over the caller's for a key both set (stage)" "48" "${KB_STAGE_BACKLOG:-}"
eq "  …and for a type"                                     "7"  "${KB_TYPE_FR:-}"
CHANGED=""
for v in $AMBIENT; do [[ "${!v-}" == "ambient-$v" ]] || CHANGED+="$v "; done
eq "  …and every derived ambient KB_* knob is left alone (control)" "" "$CHANGED"
# A FAILED resolve clears nothing it did not reach: the board source is where the keys change.
export KB_STAGE_DONE=999
rc=0; kb_resolve_env "$TMP/nope-board.env" 2>/dev/null || rc=$?
eq "an UNREADABLE board env (rc 2) is refused before the keys are touched" "2|999" "$rc|${KB_STAGE_DONE:-}"
# shellcheck disable=SC2086
unset ${!KB_STAGE_@} ${!KB_TYPE_@} $AMBIENT
eval "$AMBIENT_WAS"
unset AMBIENT AMBIENT_WAS CHANGED LEAKED v
reset_env

# ---------------------------------------------------------------------------
echo "== kb_resolve_env — failure return codes =="
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
rc=0; kb_resolve_env "$TMP/nope-board.env" 2>/dev/null || rc=$?
eq "unreadable board env → rc 2" "2" "$rc"

reset_env   # empty host env ⇒ no KBCARD_API anywhere
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "no KBCARD_API → rc 3" "3" "$rc"

reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/absent.token\""; } > "$TMP/.kanban-x-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "unreadable token file → rc 5" "5" "$rc"

# ---------------------------------------------------------------------------
echo "== kb_resolve_env / kb_load_config --no-token — a board env read for its IDS only (card#10381) =="
# The opt-in drops exactly the two token refusals, and each case is paired with the SAME fixture
# resolved without the flag, so a fixture that never reached rc 7 / rc 5 cannot pass for one.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
echo 'export KB_BOARD_ID=42' > "$TMP/.kanban-x-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "UNDECLARED token, no flag → rc 7 (the fixture reaches the refusal)" "7" "$rc"
KB_TOKEN_FILE="$TMP/STALE-FROM-A-PREVIOUS-RESOLVE.token"
rc=0; msg="$(kb_resolve_env "$TMP/.kanban-x-board.env" --no-token 2>&1 >/dev/null)" || rc=$?
eq "  --no-token → rc 0, and says nothing"                  "0|" "$rc|$msg"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" --no-token 2>/dev/null || rc=$?
eq "  …publishing the board's ids and env, and NO token file" \
   "0|42|$TMP/.kanban-x-board.env|" "$rc|${KB_BOARD_ID:-}|${KB_BOARD_ENV:-}|${KB_TOKEN_FILE:-}"
echo "export KBCARD_TOKEN_FILE=\"$TMP/absent.token\"" >> "$TMP/.kanban-x-board.env"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" 2>/dev/null || rc=$?
eq "UNREADABLE token, no flag → rc 5 (the fixture reaches the refusal)" "5" "$rc"
rc=0; kb_resolve_env "$TMP/.kanban-x-board.env" --no-token 2>/dev/null || rc=$?
eq "  --no-token → rc 0, the declared path still published" "0|$TMP/absent.token" "$rc|${KB_TOKEN_FILE:-}"
# The loader: rc 0 on the same unreadable token, and KB_TOKEN left empty rather than read.
KB_TOKEN="STALE"
rc=0; kb_load_config x --no-token 2>/dev/null || rc=$?
eq "kb_load_config x --no-token, unreadable token → rc 0, KB_TOKEN empty" "0|42|" "$rc|${KB_BOARD_ID:-}|$KB_TOKEN"
rc=0; kb_load_config x 2>/dev/null || rc=$?
eq "  control: kb_load_config x without the flag → rc 2"   "2" "$rc"
# NOT READ, not read-and-failed: the unreadable fixture above cannot tell the two apart, so the
# same load against a READABLE token file holding a sentinel must leave that sentinel in no shell
# variable and no output. The sentinel is spelled in two halves everywhere in this file, so the
# only place its joined value exists is the token file — `set` finding it means the load read it.
printf '%s%s\n' NOTOKEN- SENTINEL-7f3a > "$TMP/readable.token"
_nt_line="export KBCARD_TOKEN_FILE=\"$TMP/readable.token\""
sed -i '$d' "$TMP/.kanban-x-board.env"; echo "$_nt_line" >> "$TMP/.kanban-x-board.env"
rc=0; kb_load_config x 2>/dev/null || rc=$?
eq "READABLE token, no flag → rc 0 and KB_TOKEN holds it (the fixture is readable)" \
   "0|1" "$rc|$(grep -c 'NOTOKEN-''SENTINEL-7f3a' <<<"$KB_TOKEN")"
KB_TOKEN="STALE"
rc=0; msg="$(kb_load_config x --no-token 2>&1)" || rc=$?
eq "  --no-token → rc 0 and nothing printed" "0|" "$rc|$msg"
rc=0; kb_load_config x --no-token 2>/dev/null || rc=$?
eq "  --no-token → KB_TOKEN empty, and the token's value in NO variable of this shell" \
   "0||0" "$rc|$KB_TOKEN|$(set | grep -c 'NOTOKEN-''SENTINEL-7f3a')"
# Control: the same fixture against a copy of the lib whose --no-token arm reads the file (the
# mutation the unreadable fixture could not see). Both variable shapes must red.
for _nt_mut in 's|^        KB_TOKEN=""$|        KB_TOKEN="$(cat "$KB_TOKEN_FILE" 2>/dev/null)"|' \
               's|^        KB_TOKEN=""$|        KB_TOKEN=""; _kb_peek="$(cat "$KB_TOKEN_FILE")"|'; do
    sed "$_nt_mut" "$LIB" > "$TMP/mut-notoken-lib.sh"
    cmp -s "$TMP/mut-notoken-lib.sh" "$LIB" && bad "no-token control: the lib mutation matched nothing"
    # shellcheck disable=SC1091
    _nt_seen="$(unset _KB_BOARD_LIB_LOADED; source "$TMP/mut-notoken-lib.sh"; kb_load_config x --no-token 2>/dev/null; set | grep -c 'NOTOKEN-''SENTINEL-7f3a' || true)"
    eq "  control: a --no-token arm that reads the file IS seen ($_nt_mut)" "true" "$([[ "$_nt_seen" -gt 0 ]] && echo true || echo false)"
done
unset _nt_mut _nt_seen _nt_line
KB_TOKEN=""
rm -f "$TMP/.kanban-x-board.env"

# ---------------------------------------------------------------------------
echo "== kb_load_config — the board-env-missing error names its fix (roundtable #89) =="

# A box with real board envs under non-dev names but NO ~/.kanban-dev-board.env and no
# KBCARD_BOARD_ENV: a bare (default) load must exit 2 AND tell the operator how to recover —
# name --board / KBCARD_BOARD_ENV and list the boards that DO exist. The rc-3/rc-4 sibling arms
# already name their fix; this one didn't, so a fresh non-`dev` box read the tool as "broken".
reset_env
rm -f "$TMP"/.kanban-*-board.env "$TMP/.kanban-dev-board.env"
unset KBCARD_BOARD_ENV
echo 'KB_BOARD_ID=7' > "$TMP/.kanban-sola-board.env"
echo 'KB_BOARD_ID=9' > "$TMP/.kanban-sandbox-board.env"
rc=0; msg="$(kb_load_config "" 2>&1 >/dev/null)" || rc=$?
eq "bare load, no default board → rc 2" "2" "$rc"
case "$msg" in *"board env file not readable"*) ok "  names the unreadable default env" ;;
    *) bad "  missing the base 'not readable' line: '$msg'" ;; esac
case "$msg" in *KBCARD_BOARD_ENV*) ok "  names KBCARD_BOARD_ENV as a fix" ;;
    *) bad "  error omits KBCARD_BOARD_ENV: '$msg'" ;; esac
case "$msg" in *"--board"*) ok "  names --board as a fix" ;;
    *) bad "  error omits --board: '$msg'" ;; esac
case "$msg" in *sola*sandbox*|*sandbox*sola*) ok "  lists the discovered boards (sola, sandbox)" ;;
    *) bad "  error does not list discovered boards: '$msg'" ;; esac

# A --board NAME whose env file is absent points at THAT file (not the default) and still names --board.
reset_env
rm -f "$TMP"/.kanban-*-board.env "$TMP/.kanban-dev-board.env"
unset KBCARD_BOARD_ENV
rc=0; msg="$(kb_load_config nope 2>&1 >/dev/null)" || rc=$?
eq "--board nope, no such env → rc 2" "2" "$rc"
case "$msg" in *".kanban-nope-board.env"*) ok "  names the named board's own env file" ;;
    *) bad "  --board error names wrong file: '$msg'" ;; esac
case "$msg" in *"--board"*) ok "  still points at --board" ;;
    *) bad "  --board error unhelpful: '$msg'" ;; esac

# No board envs on the box at all: still names the fix, says none were found (no empty list dangling).
reset_env
rm -f "$TMP"/.kanban-*-board.env "$TMP/.kanban-dev-board.env"
unset KBCARD_BOARD_ENV
rc=0; msg="$(kb_load_config "" 2>&1 >/dev/null)" || rc=$?
eq "no board envs → still rc 2" "2" "$rc"
case "$msg" in *"no ~/.kanban-*-board.env files found"*) ok "  says no board envs were found" ;;
    *) bad "  empty-discovery message unclear: '$msg'" ;; esac

# card#10385: kb_resolve_env publishes an EMPTY id for a board env that declares none, and every
# kb_load_config caller is board-scoped — an empty id reached the wire as `/boards//…` or as an
# unscoped `board_id= external_id:<ref>` search over every board. The refusal is the loader's, so
# no caller can forget it, and it comes before the token is read.
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
echo 'secret-tok' > "$TMP/load-config.token"
echo "export KBCARD_TOKEN_FILE=\"$TMP/load-config.token\"" > "$TMP/.kanban-noid-board.env"   # declares NO id
{ echo 'export KB_BOARD_ID=5'; echo "export KBCARD_TOKEN_FILE=\"$TMP/load-config.token\""; } > "$TMP/.kanban-five-board.env"
KB_TOKEN=""
rc=0; msg="$(kb_load_config noid 2>&1 >/dev/null)" || rc=$?
eq "board env declaring no KB_BOARD_ID → rc 2"               "2" "$rc"
eq "  …naming the env and the missing key"                  "true" "$(has "$TMP/.kanban-noid-board.env declares no KB_BOARD_ID" "$msg")"
eq "  …and how to choose a board"                           "true" "$(has '--board <name>' "$msg")"
kb_load_config noid 2>/dev/null || true
eq "  …and reads no token"                                  "" "$KB_TOKEN"
rc=0; kb_load_config five 2>/dev/null || rc=$?
eq "control: an env declaring 5 → rc 0, id 5, token read"   "0|5|secret-tok" "$rc|$KB_BOARD_ID|$KB_TOKEN"
KB_TOKEN=""

# ---------------------------------------------------------------------------
echo "== kb_load_host_env =="
reset_env
{ echo 'export KBCARD_API="https://host.test/api/v3"'
  echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""
  echo 'export KANBAN_EXPECTED_HOST="host.test"'; } > "$KANBAN_HOST_ENV"
kb_load_host_env
eq "publishes KB_API from the host env"          "https://host.test/api/v3" "${KB_API:-}"
eq "publishes KB_HOST_TOKEN_FILE"                "$TMP/host.token" "${KB_HOST_TOKEN_FILE:-}"

# The regression the gated mode caused: a stray ambient KBCARD_API must NOT stop the host env
# from loading, or KANBAN_EXPECTED_HOST vanishes and every https-host guard fail-closes.
reset_env
{ echo 'export KBCARD_API="https://host.test/api/v3"'
  echo "export KBCARD_TOKEN_FILE=\"$TMP/host.token\""
  echo 'export KANBAN_EXPECTED_HOST="host.test"'; } > "$KANBAN_HOST_ENV"
export KBCARD_API="https://ambient.test/api/v3"
kb_load_host_env
eq "ambient KBCARD_API still wins"                        "https://ambient.test/api/v3" "${KB_API:-}"
eq "  but the host env STILL loaded (KANBAN_EXPECTED_HOST)" "host.test" "${KANBAN_EXPECTED_HOST:-}"
eq "  and the host token default STILL loaded"             "$TMP/host.token" "${KB_HOST_TOKEN_FILE:-}"

# No host env at all must not fail (it reads no token, so it has nothing to fail on).
reset_env
rm -f "$KANBAN_HOST_ENV"
# Sentinel, same reason as the rc-7 block above: reset_env UNSETS KB_API, so "empty
# afterwards" was already true before kb_load_host_env ran and the line passed against a
# function that never assigned. A stale KB_API from a previous host env is the thing worth
# catching, so seed one and require this call to have overwritten it.
KB_API="$TMP/STALE-API-FROM-A-PREVIOUS-LOAD"
rc=0; kb_load_host_env || rc=$?
eq "no host env → still rc 0" "0" "$rc"
eq "  KB_API empty"           ""  "${KB_API:-}"
: > "$KANBAN_HOST_ENV"

# ---------------------------------------------------------------------------
echo "== kb_board_env_for =="
reset_env
rm -f "$TMP"/.kanban-*-board.env
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-a-board.env"
echo 'KB_BOARD_ID=99' > "$TMP/.kanban-b-board.env"
eq "finds the env whose KB_BOARD_ID matches" "$TMP/.kanban-a-board.env" "$(kb_board_env_for 42 2>/dev/null)"
eq "finds the other one"                     "$TMP/.kanban-b-board.env" "$(kb_board_env_for 99 2>/dev/null)"
rc=0; kb_board_env_for 7 >/dev/null 2>&1 || rc=$?
eq "no match → rc 1" "1" "$rc"

# An env that sets NO KB_BOARD_ID must never match — with KB_BOARD_ID leaked from the caller
# it would otherwise match every lookup.
reset_env
rm -f "$TMP"/.kanban-*-board.env
echo 'KB_STAGE_BACKLOG=1' > "$TMP/.kanban-noid-board.env"   # sets no KB_BOARD_ID
KB_BOARD_ID=42   # a leaked global from an earlier resolve
rc=0; kb_board_env_for 42 >/dev/null 2>&1 || rc=$?
eq "env with no KB_BOARD_ID does not false-match a leaked KB_BOARD_ID" "1" "$rc"
unset KB_BOARD_ID

# A duplicate KB_BOARD_ID is arbitrary either way — the defect is being silent about it.
reset_env
rm -f "$TMP"/.kanban-*-board.env
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-dup1-board.env"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-dup2-board.env"
warn="$(kb_board_env_for 42 2>&1 >/dev/null || true)"
case "$warn" in
    *"2 board envs set KB_BOARD_ID=42"*) ok "duplicate KB_BOARD_ID warns loudly" ;;
    *) bad "duplicate KB_BOARD_ID did not warn: '$warn'" ;;
esac
[[ -n "$(kb_board_env_for 42 2>/dev/null)" ]] && ok "duplicate still returns a usable path" \
    || bad "duplicate returned no path"

# A board env that is unparsable must not abort the scan or match.
reset_env
rm -f "$TMP"/.kanban-*-board.env
echo 'this is ( not valid shell' > "$TMP/.kanban-broken-board.env"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-good-board.env"
eq "a broken board env is skipped, not fatal" "$TMP/.kanban-good-board.env" "$(kb_board_env_for 42 2>/dev/null)"

# ---------------------------------------------------------------------------
echo "== kb_board_env_get =="
# get1: read one var the way a caller does (first line; the '.' sentinel is never read).
get1() { local v; IFS= read -r v <<<"$(kb_board_env_get "$1" "$2")"; printf '%s' "$v"; }

reset_env
rm -f "$TMP"/.kanban-*-board.env
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/board.token\""; } > "$TMP/.kanban-a-board.env"
eq "reports the board env's own KBCARD_TOKEN_FILE" "$TMP/board.token" \
   "$(get1 "$TMP/.kanban-a-board.env" KBCARD_TOKEN_FILE)"

# Empty (not the inherited host value) when the board env sets none — otherwise the caller
# would read the host's override back as a per-board one and never fall through its ladder.
reset_env
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-b-board.env"
export KBCARD_TOKEN_FILE="$TMP/host.token"   # as kb_load_host_env would have left it
eq "empty when the board env sets none (host value not echoed back)" "" \
   "$(get1 "$TMP/.kanban-b-board.env" KBCARD_TOKEN_FILE)"

# A token path containing a space must survive intact (no word-splitting).
reset_env
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/tok with space.token\""; } > "$TMP/.kanban-sp-board.env"
eq "a token path with a space survives" "$TMP/tok with space.token" \
   "$(get1 "$TMP/.kanban-sp-board.env" KBCARD_TOKEN_FILE)"

# Multi-var read: the exact call board-card-start makes for its stage ids. An unset OPTIONAL
# key must come back EMPTY and must not shift a later value into its place.
reset_env
{ echo 'KB_BOARD_ID=42'; echo 'export KB_STAGE_IN_PROGRESS=84'; echo 'export KB_STAGE_BACKLOG=83'
  echo 'export KB_STAGE_PRIORITIZED=86'; } > "$TMP/.kanban-noheld-board.env"   # NO KB_STAGE_HELD
{ IFS= read -r ip; IFS= read -r bl; IFS= read -r pr; IFS= read -r hl; } \
    <<<"$(kb_board_env_get "$TMP/.kanban-noheld-board.env" KB_STAGE_IN_PROGRESS KB_STAGE_BACKLOG KB_STAGE_PRIORITIZED KB_STAGE_HELD)"
eq "multi-var: in_progress" "84" "$ip"
eq "multi-var: backlog"     "83" "$bl"
eq "multi-var: prioritized" "86" "$pr"
eq "multi-var: an unset optional KB_STAGE_HELD reads EMPTY (no shift)" "" "$hl"

# THE LEAK: board envs `export` their keys, so another board's value is live in an operator
# shell. A board env that omits an optional key must NOT inherit it.
reset_env
export KB_STAGE_HELD=88   # leaked from a previously-sourced board env
{ IFS= read -r ip; IFS= read -r bl; IFS= read -r pr; IFS= read -r hl; } \
    <<<"$(kb_board_env_get "$TMP/.kanban-noheld-board.env" KB_STAGE_IN_PROGRESS KB_STAGE_BACKLOG KB_STAGE_PRIORITIZED KB_STAGE_HELD)"
eq "a leaked KB_STAGE_HELD is NOT reported as this board's" "" "$hl"
unset KB_STAGE_HELD

reset_env
export KBCARD_TOKEN_FILE="$TMP/host.token"
eq "a leaked KBCARD_TOKEN_FILE is NOT reported as this board's" "" \
   "$(get1 "$TMP/.kanban-noheld-board.env" KBCARD_TOKEN_FILE)"

# kb_board_env_get must not leak the board env into the caller.
# ⛔ CALLED DIRECTLY, NOT THROUGH get1 — and that is the whole assertion. get1 runs
# kb_board_env_get inside a `$( )` command substitution, which is itself a subshell, so a
# leak could never have reached this shell no matter what the function did: routed through
# get1 this line was incapable of failing, and stayed green under a mutation that replaced
# the function's own `( )` isolation with a plain `{ }` group. Driving the function in THIS
# shell is what puts its isolation, rather than get1's, under test. The sentinel is the
# second half: the board env sets KB_BOARD_ID=42, so a leak OVERWRITES a value the caller
# owns — asserting an empty string could not tell "did not leak" from "never ran".
reset_env
KB_BOARD_ID="SENTINEL-OWNED-BY-THE-CALLER"
kb_board_env_get "$TMP/.kanban-a-board.env" KBCARD_TOKEN_FILE >/dev/null
eq "does not leak the board env's KB_BOARD_ID into the caller" \
   "SENTINEL-OWNED-BY-THE-CALLER" "${KB_BOARD_ID:-}"

# ---------------------------------------------------------------------------
echo "== kb_snapshot_boards_file — the roster path: override, else the HOME default =="
unset KANBAN_SNAPSHOT_BOARDS
eq "unset ⇒ ~/.kanban-snapshot-boards" "$HOME/.kanban-snapshot-boards" "$(kb_snapshot_boards_file)"
eq "set ⇒ the override" "$TMP/elsewhere" "$(KANBAN_SNAPSHOT_BOARDS="$TMP/elsewhere" kb_snapshot_boards_file)"
eq "set but empty ⇒ ~/.kanban-snapshot-boards" "$HOME/.kanban-snapshot-boards" \
   "$(KANBAN_SNAPSHOT_BOARDS="" kb_snapshot_boards_file)"

# ---------------------------------------------------------------------------
echo "== kb_board_roster — the roster file, then DISCOVERY as the fallback =="
# The parser half is board-snapshot's inline block hoisted for its second caller; the fallback
# half is new, and it is the one that can fail SILENTLY — a box with no roster file must
# report on the boards it has, not on an empty set that renders as a healthy quiet report.
reset_env
rm -f "$TMP"/.kanban-*-board.env
export KANBAN_SNAPSHOT_BOARDS="$TMP/.kanban-snapshot-boards"
{ echo '# a comment line'
  echo ''
  echo '   dev:Board 5 (kanban-board)'
  echo 'toolkit'
  echo '  spaced name  :Label: with a colon'
  echo ':nameless'
} > "$KANBAN_SNAPSHOT_BOARDS"
roster="$(kb_board_roster)"
eq "one line per usable entry (comment, blank and nameless dropped)" "3" \
   "$(printf '%s\n' "$roster" | grep -c .)"
eq "a name:label line splits at the FIRST colon" "dev	Board 5 (kanban-board)" \
   "$(printf '%s\n' "$roster" | sed -n 1p)"
eq "a line with no colon takes its name as its label" "toolkit	toolkit" \
   "$(printf '%s\n' "$roster" | sed -n 2p)"
eq "whitespace is stripped from the NAME and the label kept verbatim" "spacedname	Label: with a colon" \
   "$(printf '%s\n' "$roster" | sed -n 3p)"

# The fallback: no roster file at all ⇒ every board env on the box, label = name.
rm -f "$KANBAN_SNAPSHOT_BOARDS"
echo 'KB_BOARD_ID=7' > "$TMP/.kanban-sola-board.env"
echo 'KB_BOARD_ID=9' > "$TMP/.kanban-sandbox-board.env"
eq "with no roster it discovers every board env" "sandbox	sandbox
sola	sola" "$(kb_board_roster | LC_ALL=C sort)"
# A roster file present but holding nothing usable is the same case as none — the count, not
# the file's existence, is what decides.
printf '# only a comment\n\n' > "$KANBAN_SNAPSHOT_BOARDS"
eq "an unusable roster file falls back the same way" "2" "$(kb_board_roster | grep -c .)"
# The control: with the roster usable again, discovery must NOT also fire (or the two would
# concatenate and every board on the box would be reported twice).
printf 'dev:D\n' > "$KANBAN_SNAPSHOT_BOARDS"
eq "control: a usable roster suppresses discovery" "dev	D" "$(kb_board_roster)"
# And a box with neither returns nothing at all, quietly — the caller decides what that means.
rm -f "$KANBAN_SNAPSHOT_BOARDS" "$TMP"/.kanban-*-board.env
eq "no roster and no board env ⇒ empty output" "" "$(kb_board_roster)"
expect_rc "…at rc 0 (emptiness is not an error here)" 0 kb_board_roster
unset KANBAN_SNAPSHOT_BOARDS

# ---------------------------------------------------------------------------
echo "== kb_read_token =="
reset_env
kb_read_token "$TMP/board.token"
eq "reads the token content"        "board-token"      "${KB_TOKEN:-}"
eq "publishes the token file path"  "$TMP/board.token" "${KB_TOKEN_FILE:-}"
kb_read_token "$TMP/tok with space.token"
eq "reads a token path with a space" "spaced-token" "${KB_TOKEN:-}"
rc=0; kb_read_token "$TMP/absent.token" || rc=$?
eq "unreadable token → rc 1 (returns, never exits)" "1" "$rc"

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: HTTP failure carries status + body (card #4337) =="
# curl is stubbed as a shell function (shadows the binary for the sourced lib) so the
# checks are network-free. The stub consumes the herestring auth on fd 0 and emits the
# lib's -w marker exactly as real curl would.
reset_env
FETCH_LOG="$TMP/fetch-failures.log"

# The stub EMULATES real curl's -f semantics (body discarded, rc 22 on non-2xx) so
# reintroducing -f into curl_opts reds the body checks below (mutation-sensitive).
_stub_curl_respond() { # <body> <status>
    cat >/dev/null
    local a
    for a in "${_STUB_ARGS[@]}"; do
        if [[ "$a" == -f* && "$2" != 2* ]]; then return 22; fi
    done
    printf '%s\n__HTTP__%s' "$1" "$2"
    return 0
}
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":"forbidden: token lacks board scope"}' 403; }
# A token-shaped token, not `tok`: the failure arms mask the literal bearer (card#9777), and `tok`
# is a substring of this body's own prose ("token"), which no real bearer is.
rc=0; out="$(KB_FETCH_LOUD=1 KB_LOG_FILE="$FETCH_LOG" fetch_board_cards "https://api.example" fetch-4337-token-0123456789 8 2>"$TMP/fetch.err")" || rc=$?
eq "HTTP 403 on page 1 → rc 1"                    "1" "$rc"
eq "HTTP 403 → no data on stdout"                 ""  "$out"
grep -q "HTTP-403" "$FETCH_LOG" && ok "failure log carries the HTTP status" || bad "failure log missing HTTP-403"
grep -q "forbidden: token lacks board scope" "$FETCH_LOG" && ok "failure log carries the error body (403 vs 422 distinguishable)" || bad "failure log lost the error body"
grep -q "HTTP 403" "$TMP/fetch.err" && ok "loud mode surfaces the status on stderr" || bad "stderr missing HTTP 403"

curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":{"stage_id":["invalid"]}}' 422; }
: > "$FETCH_LOG"
rc=0; KB_FETCH_LOUD=1 KB_LOG_FILE="$FETCH_LOG" fetch_board_cards "https://api.example" tok 8 >/dev/null 2>&1 || rc=$?
grep -q "HTTP-422" "$FETCH_LOG" && ok "a 422 logs as HTTP-422, not a generic curl rc" || bad "422 indistinguishable in log"

curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"data":[{"id":7}],"meta":{"last_page":1,"total":1}}' 200; }
rc=0; out="$(fetch_board_cards "https://api.example" tok 8)" || rc=$?
eq "200 single page → rc 0"          "0" "$rc"
eq "200 single page → data returned" '[{"id":7}]' "$out"

curl() { cat >/dev/null; return 7; }
: > "$FETCH_LOG"
rc=0; KB_FETCH_LOUD=1 KB_LOG_FILE="$FETCH_LOG" fetch_board_cards "https://api.example" tok 8 >/dev/null 2>&1 || rc=$?
eq "transport failure on page 1 → rc 1" "1" "$rc"
grep -q "FAILED-FETCH curl-rc=7" "$FETCH_LOG" && ok "transport failure keeps the curl-rc log line" || bad "transport log line regressed"
unset -f curl

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: short-read rc 4 vs dedup artifact (card #4338) =="
# Page-aware stub: selects the per-page payload by the request's id WINDOW, then emits it
# through the shared _stub_curl_respond core (the single owner of the stdin-drain +
# __HTTP__<status> convention) at a fixed 200. The walk keys every request after the first on
# `id<C`, C the last id of the page before (card#10626), so a request with no window is page 1
# and a request for `id<C` is the page that FOLLOWS the one ending in C. A fixture's pages must
# therefore be id-DESCENDING and each wholly below the one before — the real server's order.
# A window no page follows answers a body with no card array, which the walk refuses: a stub
# that guessed would let a wrongly-keyed request pass as a read.
_stub_page_curl() { # uses _PAGES assoc: _PAGES[<n>]=<json>
    local a cur="" k=1 prev
    for a in "${_STUB_ARGS[@]}"; do
        [[ "$a" =~ id%3C([0-9]+) ]] && cur="${BASH_REMATCH[1]}"
    done
    if [[ -n "$cur" ]]; then
        k=""
        for prev in "${!_PAGES[@]}"; do
            [[ "$(jq -r '.data[-1].id // empty' <<<"${_PAGES[$prev]}" 2>/dev/null)" == "$cur" ]] && k=$((prev + 1))
        done
        [[ -n "$k" ]] || { _stub_curl_respond "{\"stub\":\"no page follows id<$cur\"}" 200; return; }
    fi
    _stub_curl_respond "${_PAGES[$k]}" 200
}
declare -A _PAGES

# GENUINE short read: server claims total=3, delivers 2 rows on the only page.
curl() { _STUB_ARGS=("$@"); _stub_page_curl; }
_PAGES=( [1]='{"data":[{"id":1},{"id":2}],"meta":{"last_page":1,"total":3}}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/short.err")" || rc=$?
eq "genuine short read → rc 4"                 "4" "$rc"
eq "genuine short read still emits the partial data" '[{"id":1},{"id":2}]' "$out"
grep -q "INCOMPLETE" "$TMP/short.err" && ok "genuine short read warns INCOMPLETE" || bad "missing INCOMPLETE warn"

# A DUPLICATE NO LONGER EXCUSES A SHORTFALL (card#10626). The census used to read "rows
# delivered >= total, distinct < total" as a page-boundary shift that dedup had collapsed, and
# answered rc 0 "read complete". The shift that delivers a row twice is the one that skips a
# row, so that verdict stood over a missing card. Here the server claims 3 and delivers 3 rows,
# one of them twice: two distinct cards, one card unaccounted for → rc 4.
_PAGES=( [1]='{"data":[{"id":3},{"id":2},{"id":2}],"meta":{"last_page":1,"total":3}}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/dedup.err")" || rc=$?
eq "a repeated row covering the total → rc 4, not rc 0 (card#10626)" "4" "$rc"
eq "…still emits the distinct partial data"   '[{"id":3},{"id":2}]' "$out"
eq "…and says the rows were not distinct cards" "true" \
   "$(has 'board has 3 cards but pages delivered 3 rows, only 2 of them distinct — list INCOMPLETE' "$(cat "$TMP/dedup.err")")"
eq "…and never calls the read complete" "false" "$(has 'read complete' "$(cat "$TMP/dedup.err")")"

# Positive control: clean two-page read, totals agree → rc 0, silent.
page1c="$(jq -nc '{"data":[range(201;1;-1)|{id:.}],"meta":{"last_page":2,"total":201}}')"
page2b='{"data":[{"id":1}],"meta":{"last_page":1,"total":1}}'
_PAGES=( [1]="$page1c" [2]="$page2b" )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/clean.err")" || rc=$?
eq "clean two-page read → rc 0"                "0" "$rc"
eq "clean two-page read → 201 cards"           "201" "$(printf '%s' "$out" | jq 'length')"
[[ -s "$TMP/clean.err" ]] && bad "clean read must be silent on stderr" || ok "clean read silent"

# ---------------------------------------------------------------------------
echo "== _kb_dedup_pages: each id's first row, in first-seen order =="
# The reference states the rule directly and compares every pair of rows; the lib must answer
# byte for byte what it answers, stdout and rc both.
_dd_ref() {
    jq -c -s '(add // []) | reduce .[] as $c ([]; if any(.[]; .id == $c.id) then . else . + [$c] end)' 2>/dev/null
}
_dd_case() { # <label> <pages> <expected stdout>
    local ref got ref_rc=0 got_rc=0
    ref="$(printf '%s\n' "$2" | _dd_ref)" || ref_rc=$?
    got="$(printf '%s\n' "$2" | _kb_dedup_pages)" || got_rc=$?
    eq "$1" "$3" "$got"
    eq "$1 — as the reference" "$ref_rc|$ref" "$got_rc|$got"
}
# Ids run 9, "5", 5, 2, so sorting by id would reorder them; `n` says which row survived.
_DD_P1='[{"id":9,"n":1},{"id":"5","n":2},{"id":5,"n":3},{"id":9,"n":4}]'
_DD_P2='[{"id":5,"n":5},{"id":2,"n":6},{"id":"5","n":7},{"id":9,"n":8}]'
_dd_case "duplicates across pages, 5 beside \"5\"" "$_DD_P1"$'\n'"$_DD_P2" \
    '[{"id":9,"n":1},{"id":"5","n":2},{"id":5,"n":3},{"id":2,"n":6}]'
_dd_case "a null id and a missing one are one id, \"null\" is another" \
    '[{"id":"null","n":1},{"n":2}]'$'\n''[{"id":null,"n":3},{"id":1,"n":4}]' \
    '[{"id":"null","n":1},{"n":2},{"id":1,"n":4}]'
_dd_case "5 and 5.0 are one id"  '[{"id":5,"n":1},{"id":5.0,"n":2}]' '[{"id":5,"n":1}]'
_dd_case "an empty page"         '[]'            '[]'
_dd_case "no pages"              ''              '[]'
_dd_case "a lone non-object row" '[5]'           '[5]'
_dd_case "a non-object row beside a card faults, with nothing on stdout" '[5,{"id":1}]' ''
# The same rule through the whole read.
_PAGES=( [1]="{\"data\":$_DD_P1,\"meta\":{\"total\":3}}" )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8)" || rc=$?
eq "through fetch_board_cards → rc 0 and the reference's bytes" \
   "0|$(printf '%s\n' "$_DD_P1" | _dd_ref)" "$rc|$out"

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: a card DISPLACED across a page boundary mid-walk (card#10626) =="
# The board changes BETWEEN the page requests of one walk. Under offset paging (`page=N` over the
# server's id-DESCENDING order) a row leaving the set moves every later row back one place, so the
# first row of the next page lands at the end of the page already read and is never delivered.
# A count cannot see it: add a row entering the set (a restore, which keeps its old id and lands
# mid-order) or a duplicate (a create, which lands at the head and pushes a read row forward) and
# the pages sum to meta.total again. The old census then answered rc 0 — the first case with no
# census at all (distinct == total), the second with "duplicates collapsed … read complete".
# The fixture is a STATEFUL server (tests/_board-walk-sim.sh), so each answer is computed from
# the board as it stands at that request; nothing here encodes which rows the walk should get.
#
# THE PROPERTY ASSERTED: every card that was live for the WHOLE walk is in the answer. A card
# created or archived mid-walk may legitimately be in it or not, so those are left out of the
# expected set rather than asserted either way.
# shellcheck source=/dev/null
source "$HERE/_board-walk-sim.sh"
_WALK_URLS="$TMP/walk-urls.txt"
curl() {
    _STUB_ARGS=("$@")
    local a u=""
    for a in "$@"; do [[ "$a" == *search.json* ]] && u="$a"; done
    printf '%s\n' "$u" >> "$_WALK_URLS"
    _stub_curl_respond "$(bws_respond "$u")" 200
}
_walk() { # runs one whole-board walk against the simulator; sets _W_RC / _W_OUT
    : > "$_WALK_URLS"
    _W_RC=0; _W_OUT="$(KB_FETCH_LOUD=1 fetch_board_cards "https://api.example" tok 8 2>"$TMP/walk.err")" || _W_RC=$?
}
_walk_missing() { # <expected-ids-json> → the expected ids the answer does not carry
    jq -c --argjson e "$1" '$e - [.[].id]' <<<"${_W_OUT:-[]}"
}

# DUP + LOSS, three pages. After page 1 a card on page 1 is archived (every later row moves back
# one: card 300 slides onto page 1 and page 2 starts at 299), and after page 2 a card is created
# (every row moves forward one: page 3 re-delivers card 100). Rows delivered == meta.total.
bws_init "$TMP/sim-dl" "$(jq -nc '[range(1;501)]')"
bws_after 1 archive 400
bws_after 2 create
_walk
eq "dup+loss walk → rc 0 (the board read completely, not refused)" "0" "$_W_RC"
eq "dup+loss walk → no card live for the whole walk is missing"     "[]" \
   "$(_walk_missing "$(jq -nc '[range(1;501)] - [400]')")"
eq "dup+loss walk → no id delivered twice" "0" "$(jq '[.[].id] | length - (unique | length)' <<<"${_W_OUT:-[]}")"

# SHIFT + LOSS, two pages. After page 1 a page-1 card is archived (card 100 slides onto page 1)
# and an old archived card is restored (it keeps id 50, so it lands on page 2). Every row is
# distinct and the distinct count equals meta.total, so the old census never ran.
bws_init "$TMP/sim-sl" "$(jq -nc '[range(1;301)] - [50]')" '[50]'
bws_after 1 archive 250
bws_after 1 unarchive 50
_walk
eq "shift+loss walk → rc 0"                                       "0" "$_W_RC"
eq "shift+loss walk → no card live for the whole walk is missing" "[]" \
   "$(_walk_missing "$(jq -nc '[range(1;301)] - [250, 50]')")"

# CONTROL: the same simulator with no writes. A walk that passed the two cases above by
# over-reading (or by refusing) would show here.
bws_init "$TMP/sim-ctl" "$(jq -nc '[range(1;451)]')"
_walk
eq "CONTROL: unchanged 3-page board → rc 0"         "0"   "$_W_RC"
eq "CONTROL: …exactly its 450 cards"                "450" "$(jq 'length' <<<"${_W_OUT:-[]}")"
eq "CONTROL: …in 3 requests"                        "3"   "$(bws_calls)"
[[ -s "$TMP/walk.err" ]] && bad "CONTROL: an unchanged board must be silent on stderr" || ok "CONTROL: silent on stderr"
eq "CONTROL: …and page 1 is the historic URL, byte for byte" \
   "https://api.example/tasks/search.json?q=board_id=8&limit=200&page=1" "$(head -n 1 "$_WALK_URLS")"

# A row leaving the part of the board NOT YET READ is still a short read: the census stays the
# backstop for it and reports it at rc 4 with the partial data, as before this change.
bws_init "$TMP/sim-unread" "$(jq -nc '[range(1;301)]')"
bws_after 1 archive 50
_walk
eq "a row archived below the walk's position → rc 4 (INCOMPLETE, as before)" "4" "$_W_RC"
eq "…and it is the census that says so" "true" "$(has 'list INCOMPLETE' "$(cat "$TMP/walk.err")")"

# The walk depends on TWO properties of the server's answer. Each is checked where it is
# load-bearing, and a server that breaks one is REFUSED at rc 2 — never read as a whole board.
bws_init "$TMP/sim-noid" "$(jq -nc '[range(1;451)]')"
export BWS_IGNORE_ID=1; _walk; unset BWS_IGNORE_ID
eq "a server that does not apply the id window → rc 2" "2" "$_W_RC"
eq "…with nothing emitted (bytes on stdout)"           "0" "${#_W_OUT}"
eq "…naming the broken property" "true" "$(has 'outside the requested id window' "$(cat "$TMP/walk.err")")"
bws_init "$TMP/sim-asc" "$(jq -nc '[range(1;451)]')"
export BWS_ORDER=asc; _walk; unset BWS_ORDER
eq "a server answering in ASCENDING id order → rc 2"   "2" "$_W_RC"
eq "…with nothing emitted (bytes on stdout)"           "0" "${#_W_OUT}"
eq "…naming the broken property" "true" "$(has 'not in strictly descending id order' "$(cat "$TMP/walk.err")")"

# THE WITHIN-REQUEST RACE (card#10626 review round 1): the server runs a COUNT then a separate
# SELECT (TasksController::search's Laravel paginate(), no transaction around them), so a window
# holding exactly 200 rows at COUNT time can gain a row before the SELECT runs. 200 live cards
# (101-300) below the cursor at count time ⇒ total=200, last_page=1 (frozen); a card (id 50,
# archived) is restored in the gap before the SELECT executes. The SELECT still returns 200 rows
# (LIMIT 200 hides card 50, the lowest of the 201 now-matching ids), so a walk that trusted
# last_page would end here, one card short, at rc 0 — the census cannot catch it either, since
# its own total was frozen at the same count. bws_race models the gap explicitly (distinct from
# bws_after's BETWEEN-request write).
bws_init "$TMP/sim-race" "$(jq -nc '[range(101;301)]')" '[50]'
bws_race 1 unarchive 50
_walk
eq "within-request race → rc 0 (the walk continued past the frozen last_page)" "0" "$_W_RC"
eq "within-request race → the restored card is not lost" "true" \
   "$(jq 'any(.[]; .id == 50)' <<<"${_W_OUT:-[]}")"
eq "within-request race → still exactly 201 distinct cards" "201" "$(jq 'length' <<<"${_W_OUT:-[]}")"
eq "within-request race → it cost exactly one extra request" "2" "$(bws_calls)"

unset -f _walk _walk_missing
unset _WALK_URLS _W_RC _W_OUT
curl() { _STUB_ARGS=("$@"); _stub_page_curl; }

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: meta.last_page is NEVER trusted to end the walk (card #4623, card#10626) =="
# The n<200 short-page break is the ONLY termination signal; meta.last_page is never consulted
# for it, at any value. Originally (card #4623) an ABSENT or out-of-range last_page had to fall
# through to the short-page break rather than truncate at a full page 1 (the old `// 1` default
# broke here — the #4513 miss). card#10626 review round 1 widened this from "don't trust an
# absent/invalid last_page" to "don't trust last_page at all": the server's COUNT and its SELECT
# are separate queries with no transaction around them, so even a POSITIVELY DECLARED last_page
# can be stale by the time the SELECT runs (see the within-request race case above). These three
# cases would each have truncated under the pre-round-1 code, which still trusted an explicit
# last_page<=1.

# Full 200-row page 1 with NO meta at all: must keep paging to the short page, not truncate.
full1="$(jq -nc '{"data":[range(202;2;-1)|{id:.}]}')" # 200 rows, no meta whatsoever
tail2='{"data":[{"id":2},{"id":1}]}'                 # short page → n<200 terminates
_PAGES=( [1]="$full1" [2]="$tail2" )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/nometa.err")" || rc=$?
eq "full page + no meta → rc 0"                "0"   "$rc"
eq "full page + no meta → paged to 202"        "202" "$(printf '%s' "$out" | jq 'length')"
[[ -s "$TMP/nometa.err" ]] && bad "no-meta full read must be silent on stderr" || ok "no-meta full read silent"

# last_page=0 on a full page: a non-positive value is not a meaningful declaration ⇒ unknown ⇒
# must keep paging, not break at page 1 (the same truncation class as an absent last_page).
lp0="$(jq -nc '{"data":[range(201;1;-1)|{id:.}],"meta":{"last_page":0}}')"
_PAGES=( [1]="$lp0" [2]='{"data":[{"id":1}]}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/lp0.err")" || rc=$?
eq "last_page=0 → rc 0"                        "0"   "$rc"
eq "last_page=0 → paged to 201"                "201" "$(printf '%s' "$out" | jq 'length')"

# last_page=1 EXPLICITLY DECLARED on a full page (the value pre-round-1 code trusted outright):
# must still keep paging. This is the static-fixture form of the within-request race case above
# — the server saying "done" on a full page is exactly what a stale COUNT looks like.
lp1="$(jq -nc '{"data":[range(201;1;-1)|{id:.}],"meta":{"last_page":1,"total":200}}')"
_PAGES=( [1]="$lp1" [2]='{"data":[{"id":1}]}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/lp1.err")" || rc=$?
eq "last_page=1 on a full page → rc 0, not truncated"  "0"   "$rc"
eq "last_page=1 on a full page → paged to 201"         "201" "$(printf '%s' "$out" | jq 'length')"

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: an EXACT page_cap boundary is not a false truncation (card#10626 review round 2) =="
# THE REGRESSION THIS PINS: since the walk no longer trusts meta.last_page (round 1), a board
# of EXACTLY page_cap*200 cards ends on a FULL page at the cap boundary — and a full page alone
# cannot say whether the board ends there or holds more. Measured against the round-1/round-2
# head: a 200-card board at page_cap=1 went from rc 0 (base, last_page told it "done") to rc 3
# (head, the cap fired on the only page there was). One confirming request past the cap settles
# it without guessing: EMPTY means the walk was already complete, so the cap was never really
# hit.
full_cap="$(jq -nc '{"data":[range(200;0;-1)|{id:.}]}')" # 200 rows, ids 200..1 — the whole board
_PAGES=( [1]="$full_cap" [2]='{"data":[]}' )             # the confirming request: nothing left
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 1 2>"$TMP/capexact.err")" || rc=$?
eq "exact page_cap boundary → rc 0, not rc 3"    "0"   "$rc"
eq "exact page_cap boundary → all 200 cards"     "200" "$(printf '%s' "$out" | jq 'length')"
[[ -s "$TMP/capexact.err" ]] && bad "an exact boundary must be silent on stderr" || ok "exact boundary silent"

# THE CONTROL: one card past the boundary must still be a genuine cap violation. The
# confirmation is not a second, wider cap — it only forgives an EMPTY next page.
# Two pages before the cap, because one page alone reads the same joined or not.
_PAGES=( [1]="$(jq -nc '{"data":[range(400;200;-1)|{id:.}]}')" [2]="$full_cap"
         [3]='{"data":[{"id":0}]}' )                     # one more card below the cursor
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2 2>"$TMP/capplus1.err")" || rc=$?
eq "CONTROL: page_cap*200+1 → still rc 3"                "3"   "$rc"
eq "CONTROL: …one array of the 400 pre-cap cards, not the extra one" "$(jq -nc '[range(400;0;-1)|{id:.}]')" "$out"
grep -q "stopped paging at page cap=2" "$TMP/capplus1.err" && ok "CONTROL: …names the cap hit" || bad "missing cap-hit message"

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: an unreadable 2xx is not an empty board (card#6594) =="
# The defect: `.data // []` answered a 200 carrying an HTML 502 with `[]` at rc 0 — byte-identical
# to a genuinely EMPTY board — so next-dl dropped the board's DL floor and minted from the local
# scan alone. The predicate is the ENVELOPE, not the row count: `.data` present AND an array.
# The refusal legs below are bracketed by TWO controls on the same route — a genuinely empty
# board and a one-card board — because the whole point is that a refusal and a legitimate read
# are now distinguishable; a block that passed by refusing everything would have broken a
# legitimate board read, not fixed anything.
UNREAD_LOG="$TMP/unreadable.log"
_fbc_case() { # <label> <body> <expect-rc> <expect-stdout>
    local label="$1" body="$2" exprc="$3" expout="$4" rc=0 out
    curl() { _STUB_ARGS=("$@"); _stub_curl_respond "$body" 200; }
    : > "$UNREAD_LOG"
    out="$(KB_FETCH_LOUD=1 KB_LOG_FILE="$UNREAD_LOG" fetch_board_cards "https://api.example" tok 8 2>"$TMP/unread.err")" || rc=$?
    eq "$label (rc)"     "$exprc"  "$rc"
    eq "$label (stdout)" "$expout" "$out"
}

# The measured defect input: HTTP 200 whose body is a proxy's HTML error page.
_fbc_case "200 + <html>502</html> → rc 1" '<html><head><title>502 Bad Gateway</title></head><body>502</body></html>' 1 ""
eq "…and the refusal is in the lib's own voice, naming the status" "true" \
   "$(has 'fetch_board_cards: page 1 for board 8 returned HTTP 200 with no readable card array' "$(cat "$TMP/unread.err")")"
eq "…and says what it refused to do, so the diagnostic is not just 'failed'" "true" \
   "$(has 'refusing rather than report it as an empty board' "$(cat "$TMP/unread.err")")"
eq "…and the failure log distinguishes this cause from a non-2xx" "true" \
   "$(has 'UNREADABLE-BODY' "$(cat "$UNREAD_LOG")")"
eq "…and the log carries the body, so the cause is diagnosable after the fact" "true" \
   "$(has '502 Bad Gateway' "$(cat "$UNREAD_LOG")")"

# THE CONTROL, and the one that matters most: a genuinely empty board is a legitimate state and
# must still SUCCEED. This is the real API's empty-result envelope, probed live before the fix was
# written. A predicate that cannot separate this from the case above is the wrong predicate.
_fbc_case "CONTROL: a genuinely EMPTY board still succeeds → rc 0" \
    '{"data":[],"links":{"first":"x","last":"x","prev":null,"next":null},"meta":{"current_page":1,"from":null,"last_page":1,"per_page":200,"to":null,"total":0}}' 0 "[]"
[[ -s "$TMP/unread.err" ]] && bad "an empty board must be silent on stderr" || ok "an empty board is silent on stderr"
[[ -s "$UNREAD_LOG" ]] && bad "an empty board must not write a failure-log line" || ok "an empty board writes no failure-log line"

# The other shapes that carried no readable card array. What each USED to produce differs, and
# the difference is the point — rounding them all to `[]` is what made the class look smaller
# than it was (measured at dev 0b2ea6b, HTTP 200 in every case):
#   no .data / .data null → `[]` at rc 0        — the plausible empty board
#   .data a STRING        → rc 0, EMPTY stdout  — the dedup's `reduce .[]` cannot iterate a
#                                                 string, so jq faulted into its own 2>/dev/null
#   .data an OBJECT       → rc 0, `[9]`         — a FABRICATED array: that same `reduce .[]`
#                                                 iterates an object's VALUES. This one, not the
#                                                 string, is the "garbage value" half of README's
#                                                 "never … emit a garbage value".
_fbc_case "200 + valid JSON with no .data at all → rc 1"      '{"error":"upstream connect error"}' 1 ""
_fbc_case "200 + .data null → rc 1"                           '{"data":null,"meta":{"total":0}}'   1 ""
_fbc_case "200 + .data a string → rc 1"                       '{"data":"not-an-array"}'            1 ""
_fbc_case "200 + .data an object (was a fabricated [9]) → rc 1" '{"data":{"id":9}}'                1 ""
# …and the second control, after the last of them, so the block cannot pass by refusing
# everything: a one-card board is a complete read at rc 0.
_fbc_case "CONTROL: one real card → rc 0 with the card"       '{"data":[{"id":7}],"meta":{"last_page":1,"total":1}}' 0 '[{"id":7}]'

# The refusal must not break board-snapshot's SessionStart contract: WITHOUT KB_FETCH_LOUD the
# paginator is return-code-only, and that is what keeps a fail-soft display quiet. Asserted
# separately from _fbc_case, which always sets the knob.
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '<html>502</html>' 200; }
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/quiet.err")" || rc=$?
eq "quiet mode (no KB_FETCH_LOUD) still refuses → rc 1" "1" "$rc"
eq "quiet mode emits nothing on stdout"                 ""  "$out"
[[ -s "$TMP/quiet.err" ]] && bad "quiet mode must stay silent on stderr (board-snapshot's contract)" || ok "quiet mode stays silent on stderr"

# THE SAME PREDICATE ON A LATER PAGE (card#6630) — the half card#6594 left open. An unreadable
# body on page > 1 fell back to `[]`, and `[]` is a SHORT page, which ENDS the scan: the caller
# got rc 0 and a board it had only partly read. It is now the paginator's existing rc 2, the rc
# its contract already assigns to "a page > 1 failed mid-pagination" — the same rc the curl and
# non-2xx arms return for the same page, because the difference between them is which layer
# noticed, not what the caller can trust.
#
# The two servers are asserted separately because they used to give DIFFERENT wrong answers, and
# only one of them was ever loud:
#   DECLARES meta.total  → the census caught it at rc 4 WITH the partial data (loud, consumable)
#   OMITS   meta.total   → rc 0, the partial data, and an EMPTY stderr (the silent truncation)
# A leg written only against the first would have passed on this install and asserted nothing
# about the case the card exists for.
curl() { _STUB_ARGS=("$@"); _stub_page_curl; }
UNREAD_LOG="$TMP/p2-unreadable.log"

_fbc_p2() { # <label> <page-1 body> <page-2 body> <expect-rc>
    local label="$1" exprc="$4" rc=0 out
    _PAGES=( [1]="$2" [2]="$3" )
    : > "$UNREAD_LOG"
    out="$(KB_FETCH_LOUD=1 KB_LOG_FILE="$UNREAD_LOG" fetch_board_cards "https://api.example" tok 8 2>"$TMP/p2.err")" || rc=$?
    eq "$label (rc)" "$exprc" "$rc"
    _P2_OUT="$out"
}

fullp="$(jq -nc '{"data":[range(201;1;-1)|{id:.}],"meta":{"last_page":2,"total":201}}')"
fullnm="$(jq -nc '{"data":[range(201;1;-1)|{id:.}]}')" # no meta at all — the silent-truncation server

_fbc_p2 "a server DECLARING meta.total: unreadable page 2 → rc 2 (was rc 4 + partial)" \
        "$fullp" '<html>502</html>' 2
eq "…and nothing is emitted, so no caller can act on the 200 rows page 1 did deliver" "" "$_P2_OUT"
eq "…and the refusal names the PAGE, not just the board"  "true" \
   "$(has 'fetch_board_cards: page 2 for board 8 returned HTTP 200 with no readable card array' "$(cat "$TMP/p2.err")")"
eq "…and says what it refused to do, which is NOT what page 1 refuses (an empty board)" "true" \
   "$(has 'report a TRUNCATED board as a complete read' "$(cat "$TMP/p2.err")")"
eq "…and the failure log carries the cause + the body" "true" \
   "$(has 'UNREADABLE-BODY' "$(cat "$UNREAD_LOG")")"

_fbc_p2 "a server OMITTING meta.total: unreadable page 2 → rc 2 (was rc 0, SILENT, truncated)" \
        "$fullnm" '{"error":"upstream connect error"}' 2
eq "…and nothing is emitted"                              "" "$_P2_OUT"
eq "…and the census is not what caught it (there is no total to census against)" "false" \
   "$(has 'board has ' "$(cat "$TMP/p2.err")")"

# THE CONTROL for this arm, and the one that decides whether the predicate is the right one: a
# legitimate SHORT final page is how a real multi-page read ENDS. If the page-2 refusal cannot
# tell a legitimate `{"data":[…]}` — or a legitimately EMPTY one — from an unreadable body, it
# refuses every board bigger than one page, and a block asserting only refusals would pass.
_fbc_p2 "CONTROL: a legitimate short page 2 completes the read → rc 0" "$fullnm" '{"data":[{"id":1}]}' 0
eq "…and every row from BOTH pages is emitted"            "201" "$(printf '%s' "$_P2_OUT" | jq 'length')"
[[ -s "$TMP/p2.err" ]] && bad "a legitimate two-page read must be silent on stderr" || ok "a legitimate two-page read is silent"
_fbc_p2 "CONTROL: an EMPTY page 2 is a complete read, not an unreadable one → rc 0" "$fullnm" '{"data":[],"meta":{"total":200}}' 0
eq "…and page 1's 200 rows are the answer"                "200" "$(printf '%s' "$_P2_OUT" | jq 'length')"

# Quiet mode on the LATER page too — board-snapshot reads the paginator without the knob, so a
# page-2 refusal that started printing would break the same SessionStart contract page 1's does.
_PAGES=( [1]="$fullnm" [2]='{"error":"upstream connect error"}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/p2quiet.err")" || rc=$?
eq "quiet mode: unreadable page 2 still refuses → rc 2" "2" "$rc"
eq "quiet mode: nothing on stdout"                      ""  "$out"
[[ -s "$TMP/p2quiet.err" ]] && bad "quiet mode must stay silent on a page-2 refusal too" || ok "quiet mode stays silent on a page-2 refusal"

unset -f _fbc_case _fbc_p2
unset UNREAD_LOG _P2_OUT

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: each page is parsed once, and that one parse carries every refusal =="
# The answers are served in request order, so a page can hold rows the walk's own key would never
# be answered with. `!<n>` is a curl exit status and `<status>|<body>` any status but 200.
_PF_CALLS="$TMP/pf-calls" _PF_JQ="$TMP/pf-jq"
_pf_case() { # <label> <page_cap> <expect-rc> <expect-stdout> <expect-on-stderr> <page>...
    local label="$1" cap="$2" exprc="$3" expout="$4" experr="$5" rc=0 out
    shift 5
    _PF_ANSWERS=("$@")
    : > "$_PF_CALLS"; : > "$_PF_JQ"
    out="$(
        jq() { echo x >> "$_PF_JQ"; command jq "$@"; }
        curl() {
            _STUB_ARGS=("$@")
            echo x >> "$_PF_CALLS"
            local calls answer; calls="$(wc -l < "$_PF_CALLS")"; answer="${_PF_ANSWERS[calls - 1]}"
            case "$answer" in
                '!'*)       cat >/dev/null; return "${answer#!}" ;;
                [0-9]*'|'*) _stub_curl_respond "${answer#*|}" "${answer%%|*}" ;;
                *)          _stub_curl_respond "$answer" 200 ;;
            esac
        }
        KB_FETCH_LOUD=1 fetch_board_cards "https://api.example" tok 8 "$cap" 2>"$TMP/pf.err"
    )" || rc=$?
    eq "$label (rc)"     "$exprc"  "$rc"
    eq "$label (stdout)" "$expout" "$out"
    if [[ -n "$experr" ]]; then
        eq "$label (stderr)" "true" "$(has "$experr" "$(cat "$TMP/pf.err")")"
    else
        eq "$label (stderr)" "" "$(cat "$TMP/pf.err")"
    fi
}
_pf_full() { # <jq filter over the 200 rows, ids 400..201> → a full page 1, no meta
    jq -nc "{data: ([range(400;200;-1)|{id:.}] | $1)}"
}
_PF_P1="$(_pf_full .)"
_PF_WINDOW='page 2 for board 8 returned rows outside the requested id window (id<201)'
_PF_ORDER='page 1 for board 8 is not in strictly descending id order'

_pf_case "CONTROL: two pages → rc 0, every row in order" 50 0 \
    "$(jq -nc '[range(400;200;-1), 7, 5 | {id:.}]')" "" "$_PF_P1" '{"data":[{"id":7},{"id":5}]}'
eq "…with one jq per page and one for the join" "3" "$(wc -l < "$_PF_JQ")"

_pf_case "page 2 does not arrive → rc 2" 50 2 "" 'page 2 read failed for board 8 (curl rc=7)' "$_PF_P1" '!7'
_pf_case "page 2 is HTTP 500 → rc 2"     50 2 "" 'page 2 read failed for board 8 (HTTP 500)'   "$_PF_P1" '500|{"data":[]}'

_pf_case "page 2 repeats the cursor's own row → rc 2"  50 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[{"id":201},{"id":5}]}'
_pf_case "only page 2's last row is outside → rc 2"    50 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[{"id":5},{"id":300}]}'
_pf_case "page 2 holds a string id → rc 2"             50 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[{"id":"5"}]}'
_pf_case "page 2 holds a row without an id → rc 2"     50 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[{"n":1}]}'
_pf_case "page 2 holds a row that is no object → rc 2" 50 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[5]}'
# jq reads `nan` as a number below every cursor, or refuses the body: either way the page is refused.
_pf_case "page 2 holds the id nan → rc 2" 50 2 "" 'fetch_board_cards: page 2 for board 8 returned' "$_PF_P1" '{"data":[{"id":nan}]}'
_pf_case "the window is checked past the page cap too → rc 2" 1 2 "" "$_PF_WINDOW" "$_PF_P1" '{"data":[{"id":300}]}'

_pf_case "a full page with one id twice → rc 2"        50 2 "" "$_PF_ORDER" "$(_pf_full '.[9] = .[8]')"
_pf_case "a full page with two rows swapped → rc 2"    50 2 "" "$_PF_ORDER" "$(_pf_full '[.[1], .[0]] + .[2:]')"
_pf_case "a full page with one string id → rc 2"       50 2 "" "$_PF_ORDER" "$(_pf_full '.[9].id |= tostring')"
_pf_case "a full page with string ids only → rc 2"      50 2 "" "$_PF_ORDER" "$(_pf_full 'map(.id |= tostring)')"
_pf_case "a full page whose last id is no whole number → rc 2" 50 2 "" "$_PF_ORDER" "$(_pf_full '.[199].id = 200.5')"

_pf_case "page 1's total, sent as a string, still counts → rc 4" 50 4 '[{"id":2}]' \
    'board has 3 cards but pages delivered only 1 (1 after dedup)' '{"data":[{"id":2}],"meta":{"total":"3"}}'
_pf_case "a later page's total is not the board's → rc 0" 50 0 "$(jq -nc '[range(400;200;-1), 5 | {id:.}]')" "" \
    "$_PF_P1" '{"data":[{"id":5}],"meta":{"total":999}}'
_pf_case "a total that is no number is no total → rc 0"   50 0 '[{"id":2}]' "" '{"data":[{"id":2}],"meta":{"total":[3]}}'

_pf_case "a total with a separator in it is no total → rc 0" 50 0 '[{"id":2}]' "" '{"data":[{"id":2}],"meta":{"total":"3|"}}'

_pf_case "a body cut off inside the array → rc 1" 50 1 "" 'no readable card array' '{"data":[{"id":2},{"id"'
_pf_case "page 2 cut off inside the array → rc 2" 50 2 "" 'no readable card array' "$_PF_P1" '{"data":[{"id":2},{"id"'

_pf_case "a complete body with other bytes after it is read → rc 0" 50 0 '[{"id":2}]' "" \
    '{"data":[{"id":2}],"meta":{"total":1}}<html>'
_pf_case "…and its total still counts → rc 4" 50 4 '[{"id":2}]' \
    'board has 3 cards but pages delivered only 1 (1 after dedup)' '{"data":[{"id":2}],"meta":{"total":3}}<html>'
_pf_case "two card bodies in one answer → rc 1" 50 1 "" 'syntax error in expression' '{"data":[{"id":2}]}{"data":[{"id":1}]}'
_pf_case "two card bodies on page 2, the last outside the window → rc 2" 50 2 "" "$_PF_WINDOW" \
    "$_PF_P1" '{"data":[{"id":5}]}{"data":[{"id":300}]}'

rc=0; out="$(jq() { printf '1|true||\n[{"id":2}]'; return 5; }
             curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"data":[{"id":2}]}' 200; }
             fetch_board_cards "https://api.example" tok 8)" || rc=$?
eq "a jq that dies while it prints a page → rc 1, not that page" "1|" "$rc|$out"

# Called directly, not in `$(…)`, the walk runs under the caller's errexit: jq's own status must not
# end the caller before the refusal does. In the background, because `( … ) || rc=$?` switches
# errexit off inside.
rc=0; ( curl() { _STUB_ARGS=("$@"); _stub_curl_respond '<html>502</html>' 200; }
        set -euo pipefail
        fetch_board_cards "https://api.example" tok 8 ) > "$TMP/pf.out" 2>&1 & wait $! || rc=$?
eq "a direct call under errexit refuses an unreadable page itself → rc 1" "1|" "$rc|$(cat "$TMP/pf.out")"

_pf_text=$'5|\n[{"name":"é"}]\n[]' _pf_line=""
_kb_cut_line _pf_line _pf_text
eq "_kb_cut_line moves the first line and keeps the rest" $'5|/[{"name":"é"}]\n[]' "$_pf_line/$_pf_text"
eq "…and does not change the caller's locale" "$(printf 'é' | wc -m)" "$(_kb_cut_line _pf_line _pf_text; e='é'; echo "${#e}")"

unset -f _pf_case _pf_full
unset _pf_text _pf_line _PF_CALLS _PF_JQ _PF_ANSWERS _PF_P1 _PF_WINDOW _PF_ORDER

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: a userinfo-bearing api_base never reaches the DURABLE log (card#7500) =="
# `https://user:password@host/api/v3` is a SUPPORTED api_base — kb_require_known_api_host and
# kb_require_https_host both ACCEPT it (kb-host-guard-selftest pins the row), because they judge
# the HOST. Every failure line in this loop is written to $KB_LOG_FILE, which is a FILE on disk:
# stderr in CI is at least bounded by log retention, a password in a log file is not.
#
# ⛔ ASSERTED ON THE CREDENTIAL VALUE, NEVER ON THE PRESENCE OF A MASK. A tool that printed
# `***` AND the password would satisfy a `has '***'` check and leak anyway. Paired with a HOST
# leg every time: without it a later "simplification" that redacted the whole url would pass the
# absence half while destroying the only fact these lines exist to carry.
_UI_PW='not-a-real-password-card7500'
_UI_USER='fakeuser'
_UI_BASE="https://$_UI_USER:$_UI_PW@kanban.test/api/v3"
_UI_LOG="$TMP/userinfo-fetch.log"

_ui_case() { # <label> <expect-rc>; the caller has already installed the curl stub
    local label="$1" exprc="$2" rc=0 logtext errtext
    : > "$_UI_LOG"
    KB_FETCH_LOUD=1 KB_LOG_FILE="$_UI_LOG" fetch_board_cards "$_UI_BASE" tok 8 \
        >/dev/null 2>"$TMP/userinfo-fetch.err" || rc=$?
    logtext="$(cat "$_UI_LOG")"; errtext="$(cat "$TMP/userinfo-fetch.err")"
    eq "$label (rc)" "$exprc" "$rc"
    # POSITIVE CONTROL FIRST: the legs below are assertions of ABSENCE, and an EMPTY log — a
    # renamed knob, a route that never fired — satisfies every one of them while measuring
    # nothing at all.
    eq "$label — the durable log was actually written (positive control)" "true" \
       "$(has 'GET https://' "$logtext")"
    eq "$label — the password is NOT in the durable log" "false" "$(has "$_UI_PW"   "$logtext")"
    eq "$label — the username is NOT in the durable log" "false" "$(has "$_UI_USER" "$logtext")"
    eq "$label — the HOST still is"                      "true"  "$(has 'kanban.test' "$logtext")"
    eq "$label — nor is the password on stderr"          "false" "$(has "$_UI_PW"   "$errtext")"
}

# One case per line in the loop that renders a url: the transport arm, the answered-non-2xx arm,
# and the unreadable-2xx arm. All three are error paths, which is exactly when an operator is
# most likely to paste the output somewhere.
curl() { cat >/dev/null; return 7; }
_ui_case "FAILED-FETCH (curl transport)" 1
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":"forbidden"}' 403; }
_ui_case "HTTP-403 (the server answered)" 1
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '<html>502</html>' 200; }
_ui_case "UNREADABLE-BODY (a 2xx with no card array)" 1

# …and the CONTROL that keeps the mask from being a wholesale rewrite: a base with NO userinfo
# is logged byte-identically to how it always was.
: > "$_UI_LOG"
curl() { cat >/dev/null; return 7; }
KB_FETCH_LOUD=1 KB_LOG_FILE="$_UI_LOG" fetch_board_cards "https://kanban.test/api/v3" tok 8 >/dev/null 2>&1 || true
eq "CONTROL: a userinfo-free base is logged verbatim, mask and all absent" "true" \
   "$(has 'GET https://kanban.test/api/v3/tasks/search.json?q=board_id=8' "$(cat "$_UI_LOG")")"
eq "CONTROL: …and no mask was inserted into it"                           "false" \
   "$(has '***' "$(cat "$_UI_LOG")")"
unset -f _ui_case
unset _UI_PW _UI_USER _UI_BASE _UI_LOG
unset -f curl

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: a body that ECHOES the bearer never reaches stderr or the log (card#9777) =="
# The same request sends $token in its Authorization header, and a server that renders debug
# output echoes request headers into its error page (card#9301). The stub is that server: it
# reads the header curl was fed on stdin and puts it into the body, so the token in the body is
# the one that went on the wire — not a fixture string that merely resembles it.
# ⛔ ASSERTED ON THE TOKEN'S ABSENCE, paired with a positive control that the line was written
# and that the body really carried the token (the card#7500 block's rule: an empty log or a stub
# that never echoed satisfies every absence while measuring nothing).
_ET_TOK='fetch-echo-token-9777-0123456789abcdef'
_ET_LOG="$TMP/echo-token-fetch.log"; _ET_ERR="$TMP/echo-token-fetch.err"; _ET_SEEN="$TMP/echo-token-seen"
_et_echo() { # <status> <body-prefix> <body-suffix>: echo the received auth header between them
    local hdr; hdr="$(cat)"; printf '%s' "$hdr" > "$_ET_SEEN"
    printf '%s%s%s\n__HTTP__%s' "$2" "$hdr" "$3" "$1"
}
_et_case() { # <label> <expect-rc> <log-marker>; the caller has installed the curl stub
    local label="$1" exprc="$2" marker="$3" rc=0 logtext errtext
    : > "$_ET_LOG"; : > "$_ET_SEEN"
    KB_FETCH_LOUD=1 KB_LOG_FILE="$_ET_LOG" fetch_board_cards "https://kanban.test/api/v3" "$_ET_TOK" 8 \
        >/dev/null 2>"$_ET_ERR" || rc=$?
    logtext="$(cat "$_ET_LOG")"; errtext="$(cat "$_ET_ERR")"
    eq "$label (rc)" "$exprc" "$rc"
    eq "$label — control: the stub was sent the token and echoed it" "true" "$(has "Bearer $_ET_TOK" "$(cat "$_ET_SEEN")")"
    eq "$label — the durable log line was written (positive control)" "true" "$(has "$marker" "$logtext")"
    eq "$label — …with the body in it, the token masked" "true|true" \
       "$(has 'Bearer ***' "$logtext")|$(has 'Bearer ***' "$errtext")"
    eq "$label — the token is NOT in the durable log" "false" "$(has "$_ET_TOK" "$logtext")"
    eq "$label — the token is NOT on stderr"          "false" "$(has "$_ET_TOK" "$errtext")"
}
curl() { _et_echo 500 '{"message":"Server Error","headers":"' '"}'; }
_et_case "HTTP-500 echoing the request headers" 1 'HTTP-500 {"message":"Server Error"'
curl() { _et_echo 200 '<html><pre>' '</pre></html>'; }
_et_case "UNREADABLE-BODY (a 2xx echoing the request headers)" 1 'HTTP-200 UNREADABLE-BODY <html><pre>'
# CONTROL for the mask's scope: an empty token masks nothing, so the body is logged verbatim.
curl() { cat >/dev/null; printf '%s\n__HTTP__%s' '{"error":"forbidden"}' 403; }
: > "$_ET_LOG"
KB_LOG_FILE="$_ET_LOG" fetch_board_cards "https://kanban.test/api/v3" "" 8 >/dev/null 2>&1 || true
eq "CONTROL: an empty token leaves the body byte-identical" "true|false" \
   "$(has 'HTTP-403 {"error":"forbidden"}' "$(cat "$_ET_LOG")")|$(has '***' "$(cat "$_ET_LOG")")"
unset -f _et_echo _et_case curl
unset _ET_TOK _ET_LOG _ET_ERR _ET_SEEN

echo "== kb_api: a transport failure's partial body is masked in the FAILED-CURL line (card#9777) =="
# A transfer cut off mid-body (a --max-time expiry) leaves the part already read in kb_api's
# capture, and that capture is in the FAILED-CURL log line.
reset_env
KB_API="https://kanban.test/api/v3"; KB_TOKEN="kbapi-partial-token-9777-abcdef"
_FC_LOG="$TMP/kbapi-failed-curl.log"; : > "$_FC_LOG"
curl() { local h; h="$(cat)"; printf '{"debug":"%s' "$h"; echo 'curl: (28) Operation timed out' >&2; return 28; }
rc=0; KB_LOG_FILE="$_FC_LOG" kb_api GET /tasks/1.json >/dev/null 2>&1 || rc=$?
eq "FAILED-CURL: rc \$KB_API_RC_TRANSPORT, the line written with the partial body masked" \
   "$KB_API_RC_TRANSPORT|true|true" \
   "$rc|$(has 'GET /tasks/1.json FAILED-CURL curl: (28) the request timed out — partial body: {"debug":"Authorization: Bearer ***' "$(cat "$_FC_LOG")")|$(has 'timed out' "$(cat "$_FC_LOG")")"
eq "FAILED-CURL: the token is NOT in the durable log" "false" "$(has "$KB_TOKEN" "$(cat "$_FC_LOG")")"

echo "== kb_api: a transport failure is explained in the lib's words, and none of curl's reach any stream =="
# The stub writes all that a real curl can put on either stream: part of a body, holding a line
# shaped like curl's own, then a ~/.curlrc `verbose` trace of the request, then the reason; or,
# when curl is killed, no stderr at all.
curl() {
    local h; h="$(cat)"
    printf '{"debug":"%s"}\ncurl: (99) BODYMARK\n' "$h"
    [[ -z "$_FC_SAYS" ]] || printf '* Trying\n> %s\n%s\n' "$h" "$_FC_SAYS" >&2
    return "$_FC_RC"
}
# _fc_case <curl's exit status> <curl's text> <the reason expected>
_fc_case() {
    local rc=0 err trace; _FC_RC="$1" _FC_SAYS="$2"
    : > "$_FC_LOG"
    err="$(KB_LOG_FILE="$_FC_LOG" kb_api GET /tasks/1.json 2>&1 >/dev/null)" || rc=$?
    eq "curl ($1): one line on stderr, the reason ours" \
       "$KB_API_RC_TRANSPORT|$(_kb_prog): curl failed on GET /tasks/1.json: $3" "$rc|$err"
    # With `stderr = "-"` in ~/.curlrc curl's text is on stdout, and at 2, 5 and 7 it is all there is.
    local partial=1; case "$1" in 2|5|7) partial=0 ;; esac
    eq "curl ($1): the log has the reason and $partial partial body, masked" "true|$partial|false" \
       "$(has "FAILED-CURL $3" "$(cat "$_FC_LOG")")|$(grep -c BODYMARK "$_FC_LOG")|$(has "$KB_TOKEN" "$(cat "$_FC_LOG")")"
    trace="$( { set -x; KB_LOG_FILE="$_FC_LOG" kb_api GET /tasks/1.json; } 2>&1 || true)"
    eq "curl ($1): under bash -x the reason is there; token, header and body are not" "true|false|false|false" \
       "$(has "$3" "$trace")|$(has "$KB_TOKEN" "$trace")|$(has Authorization "$trace")|$(has BODYMARK "$trace")"
    eq "curl ($1): no part of what curl quoted is on stderr, in the log or in the trace" "false" \
       "$(has PWMARK "$err$(cat "$_FC_LOG")$trace")"
}
_FC_PROXY="the proxy setting could not be parsed, or the proxy's host name could not be resolved"
_fc_case 5 "curl: (5) Unsupported proxy syntax in 'user:PWMARK/x@proxy.invalid:3128': Port number was not a decimal number" "curl: (5) $_FC_PROXY"
_fc_case 5 "curl: (5) Unsupported proxy syntax in 'http://user:a PWMARK@proxy.invalid': Malformed input" "curl: (5) $_FC_PROXY"
_fc_case 5 "curl: (5) Could not resolve proxy: PWMARK" "curl: (5) $_FC_PROXY"
_fc_case 7 "curl: (7) Unsupported proxy scheme for 'bad9://user:PWMARK@proxy.invalid'" "curl: (7) no connection to the host or its proxy, or an unsupported proxy type"
_fc_case 28 "curl: (28) Failed to connect to PWMARK port 12: Timeout" "curl: (28) the request timed out"
_fc_case 2 "curl: option --PWMARK: is unknown" "curl: (2) curl refused an option, possibly one in ~/.curlrc"
_fc_case 137 "" "curl: (137) see EXIT CODES in the curl manual"
unset -f curl _fc_case

echo "== kb_api: the real curl, with a proxy setting it cannot use =="
if command -v curl >/dev/null 2>&1; then
    for _FC_PX in 'user:PWMARK/x@proxy.invalid:3128' 'user:PWMARK#x@proxy.invalid:3128' 'user:PWMARK x@proxy.invalid:3128' \
                  'http://user:a PWMARK@proxy.invalid:3128' 'http://user:a#PWMARK@proxy.invalid:3128' 'bad9://user:PWMARK@proxy.invalid'; do
        : > "$_FC_LOG"; rc=0
        _FC_ERR="$(unset no_proxy NO_PROXY; export http_proxy="$_FC_PX"; { set -x; KB_API=http://kanban.invalid KB_LOG_FILE="$_FC_LOG" kb_api GET /tasks/1.json; } 2>&1)" || rc=$?
        eq "http_proxy='${_FC_PX//PWMARK/…}': failed, the log line written, none of the password anywhere" "$KB_API_RC_TRANSPORT|true|false" \
           "$rc|$(has 'FAILED-CURL curl: (' "$(cat "$_FC_LOG")")|$(has PWMARK "$_FC_ERR$(cat "$_FC_LOG")")"
    done
else
    echo "  skip the real-curl proxy rows (no curl on PATH)"
fi
curl() { cat >/dev/null; printf '{"ok":1}\n__HTTP__200'; echo 'Warning: noise' >&2; }
eq "control: a 2xx prints its body and nothing on stderr" '{"ok":1}' "$(kb_api GET /tasks/1.json 2>&1)"
eq "kb_api_status: a 2xx has only its body, curl's stderr nowhere" $'200\n{"ok":1}' "$(kb_api_status GET /tasks/1.json 2>&1)"

echo "== fetch_board_cards: a transport failure is explained in the lib's words, and only under KB_FETCH_LOUD =="
curl() { cat >/dev/null; echo "curl: (5) Could not resolve proxy: PWMARK" >&2; return 5; }
_FC_WHY="curl: (5) the proxy setting could not be parsed, or the proxy's host name could not be resolved"
: > "$_FC_LOG"; rc=0
_FC_ERR="$(KB_FETCH_LOUD=1 KB_LOG_FILE="$_FC_LOG" fetch_board_cards https://kanban.test/api/v3 tok 8 2>&1)" || rc=$?
eq "loud: rc 1, one line, with the reason" "1|fetch_board_cards: page 1 read failed for board 8 (curl rc=5) — $_FC_WHY" "$rc|$_FC_ERR"
eq "loud: the log line has the same reason and none of curl's text" "1|true|false" \
   "$(grep -c . "$_FC_LOG")|$(has "FAILED-FETCH curl-rc=5 — $_FC_WHY" "$(cat "$_FC_LOG")")|$(has PWMARK "$(cat "$_FC_LOG")")"
: > "$_FC_LOG"; rc=0
_FC_ERR="$(KB_LOG_FILE="$_FC_LOG" fetch_board_cards https://kanban.test/api/v3 tok 8 2>&1)" || rc=$?
eq "quiet: rc 1, and nothing on stderr or in the log" "1||" "$rc|$_FC_ERR|$(cat "$_FC_LOG")"
unset _FC_WHY
unset _FC_ERR _FC_PX _FC_PROXY _FC_RC _FC_SAYS
unset -f curl
unset _FC_LOG
reset_env

# ---------------------------------------------------------------------------
echo "== fetch_board_cards: the optional [query] — one encoded term inside the same q= (card#6771) =="
# The paginator gained a fifth argument so a caller can read the board's MATCHING cards through
# the same paging/dedup/rc machinery, rather than a second copy of it growing beside this one.
# What must hold: the term reaches the wire ENCODED as one value, the no-query URL does not move
# at all, and the two messages that claim a POPULATION say something true when the read was of a match set instead.
# argv goes to a FILE, for the reason the KB_CURL_MAX_TIME block below states in full: curl runs
# inside a "$(…)", so a stub-assigned array dies with that subshell and would assert nothing.
_QC_ARGV="$TMP/qc-curl-argv.txt"
_QC_CALLS="$TMP/qc-curl.calls"
_QC_URL() { /usr/bin/grep -m1 '^http' "$_QC_ARGV"; }
: > "$_QC_CALLS"
curl() { printf '%s\n' "$@" > "$_QC_ARGV"; printf 'x' >> "$_QC_CALLS"; _stub_curl_respond '{"data":[{"id":7}],"meta":{"last_page":1,"total":1}}' 200; }

# THE CONTROL FIRST — the historic URL, byte for byte. Every existing consumer passes no query,
# so this is the assertion that says they are untouched; the legs below only mean anything
# beside it.
fetch_board_cards "https://api.example" tok 8 >/dev/null
eq "no query → the URL is the historic whole-board spelling, unchanged" \
   "https://api.example/tasks/search.json?q=board_id=8&limit=200&page=1" "$(_QC_URL)"

fetch_board_cards "https://api.example" tok 8 50 'deploy hook' >/dev/null
eq "a query rides INSIDE the same q value, after board_id, space-encoded" \
   "https://api.example/tasks/search.json?q=board_id=8%20deploy%20hook&limit=200&page=1" "$(_QC_URL)"

# The encode is the whole defence against a search term rewriting the request: `&` would
# otherwise start a new parameter, `#` would truncate the URL at a fragment.
fetch_board_cards "https://api.example" tok 8 50 'a&b #c' >/dev/null
eq "an & or # in the term is encoded, never a new parameter or a fragment" \
   "https://api.example/tasks/search.json?q=board_id=8%20a%26b%20%23c&limit=200&page=1" "$(_QC_URL)"

# WHY jq's @uri AND NOT A HAND-ROLLED ENCODER: bash's `${s:i:1}` yields a CHARACTER, and
# `printf %02X` on it yields the CODE POINT, so the obvious 8-line encoder emits `%E9` for `é`
# where the wire needs its UTF-8 bytes `%C3%A9`. Card bodies carry non-ASCII routinely (every
# `·` and `—` in this repo's own card bodies), so that is a live case, not a curiosity.
fetch_board_cards "https://api.example" tok 8 50 'café' >/dev/null
eq "a non-ASCII term is encoded as UTF-8 BYTES, not as a code point" \
   "https://api.example/tasks/search.json?q=board_id=8%20caf%C3%A9&limit=200&page=1" "$(_QC_URL)"

# rc 5 — the encode refusal. Fail-CLOSED is the point: a dropped term would send the bare
# board_id read, i.e. the WHOLE BOARD answered as though it were the match set. Unreachable from
# any input (a non-empty string always has a non-empty @uri), so the seam is a jq that fails
# exactly that call.
jq() {
    local a
    for a in "$@"; do
        if [[ "$a" == *"@uri"* ]]; then echo "jq stub: refusing the @uri encode" >&2; return 5; fi
    done
    command jq "$@"
}
: > "$_QC_CALLS"
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 50 'deploy hook' 2>"$TMP/qc.err")" || rc=$?
eq "an unencodable term → rc 5"                        "5" "$rc"
eq "…nothing on stdout"                                ""  "$out"
eq "…and NO request was issued at all"                 ""  "$(cat "$_QC_CALLS")"
eq "…the refusal says the term could not be encoded"   "true" "$(has 'could not be encoded' "$(cat "$TMP/qc.err")")"
# It must not depend on KB_FETCH_LOUD: there is no request for a quiet caller to have logged,
# so this is the only place the cause can appear.
rc=0; fetch_board_cards "https://api.example" tok 8 50 'deploy hook' >/dev/null 2>"$TMP/qc-quiet.err" || rc=$?
eq "…and says so even without KB_FETCH_LOUD"           "true" "$(has 'could not be encoded' "$(cat "$TMP/qc-quiet.err")")"
unset -f jq
# CONTROL: with the real jq back, the same call succeeds — so the four assertions above measured
# the stub's effect on the arm, not a call that was broken anyway.
: > "$_QC_CALLS"
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 50 'deploy hook')" || rc=$?
eq "CONTROL: the same call with the real jq → rc 0"    "0" "$rc"
eq "CONTROL: …and it did issue its request"            "x" "$(cat "$_QC_CALLS")"

echo "== fetch_board_cards: what the refusals CLAIM when the read was a search =="
# meta.total and "an empty board" are claims about a POPULATION. Under a query the population is
# the match set, so the same sentences would be false about the board — the two messages that
# name one are scoped, and the no-query wording (asserted verbatim earlier in this file) is what
# they must not disturb.
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '<html>502</html>' 200; }
rc=0; KB_FETCH_LOUD=1 fetch_board_cards "https://api.example" tok 8 50 'deploy hook' >/dev/null 2>"$TMP/qs1.err" || rc=$?
eq "an unreadable page 1 under a query → still rc 1"   "1" "$rc"
eq "…and it refuses to report A SEARCH THAT MATCHED NOTHING, not an empty board" "true" \
   "$(has 'refusing rather than report it as a search that matched nothing' "$(cat "$TMP/qs1.err")")"
eq "…so it makes no claim about the board being empty" "false" \
   "$(has 'report it as an empty board' "$(cat "$TMP/qs1.err")")"

curl() { _STUB_ARGS=("$@"); _stub_page_curl; }
_PAGES=( [1]="$(jq -nc '{"data":[range(200;0;-1)|{id:.}]}')" [2]='<html>502</html>' )
rc=0; KB_FETCH_LOUD=1 fetch_board_cards "https://api.example" tok 8 50 'deploy hook' >/dev/null 2>"$TMP/qs2.err" || rc=$?
eq "an unreadable page 2 under a query → still rc 2"   "2" "$rc"
eq "…and what it refuses is a TRUNCATED RESULT SET"    "true" \
   "$(has 'report a TRUNCATED result set as a complete read' "$(cat "$TMP/qs2.err")")"

_PAGES=( [1]='{"data":[{"id":1},{"id":2}],"meta":{"last_page":1,"total":3}}' )
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 50 'deploy hook' 2>"$TMP/qs4.err")" || rc=$?
eq "a short read under a query → still rc 4"           "4" "$rc"
eq "…and the census counts MATCHES, not the board's cards" "true" \
   "$(has 'the search over board 8 matched 3 cards but pages delivered only 2' "$(cat "$TMP/qs4.err")")"
eq "…so it never says the board holds 3 cards"         "false" \
   "$(has 'board has 3 cards' "$(cat "$TMP/qs4.err")")"
# CONTROL, on the same fixture with no query: the ORIGINAL wording, which the scoping must not
# have moved for the whole-board calls, which never pass one.
rc=0; out="$(fetch_board_cards "https://api.example" tok 8 2>"$TMP/qs4c.err")" || rc=$?
eq "CONTROL: the same short read with no query → rc 4" "4" "$rc"
eq "CONTROL: …and the board wording is untouched"      "true" \
   "$(has 'board has 3 cards but pages delivered only 2' "$(cat "$TMP/qs4c.err")")"
unset -f curl _QC_URL
unset _QC_CALLS _QC_ARGV


# ---------------------------------------------------------------------------
echo "== fetch_board_cards: a caller's regular-file stderr survives the fetch (card#6661) =="
# Nothing in the fetch may be redirected to the PATH /dev/stderr, which RE-OPENS the file
# behind the caller's stderr — and a regular-file stderr
# (`kbcard list 2>run.log`, how an agent logs) is re-opened O_TRUNC, so everything written
# before the FIRST page fetch is destroyed. Clean on a pipe and on a tty, where O_TRUNC is a
# no-op — but that is NOT why no other case here sees it: none of them WRITES to its stderr
# file before the first fetch.
#
# Asserted on CONTENT and on the NUL COUNT, never on rc, which does not change.
# The failure is NUL-fill, not absence: the caller's next write lands at its OWN unchanged
# offset in the now-truncated file, so the gap between what curl re-wrote and that offset
# reads back as NUL bytes — a log of plausible length whose head is gone. A command
# substitution silently drops NULs, so a string compare cannot see them and the count is
# asserted separately.
#
# THE FIXTURE'S PROPORTIONS ARE LOAD-BEARING, and the NUL leg is a decoration without them:
# the caller must write MORE before the fetch (28 bytes) than curl writes into the truncated
# file (18), or the next write lands inside what curl wrote and overwrites it in place,
# leaving no hole and a NUL count of 0 in the presence of the bug.
_bytes()  { wc -c < "$1" | tr -d ' '; }
_nuls()   { tr -dc '\000' < "$1" | wc -c | tr -d ' '; }
# A curl that WRITES to stderr and fails, so the same block asserts whose words reach the caller:
# under KB_FETCH_LOUD the fetch's own line, and curl's never.
curl() { cat >/dev/null; printf 'curl: (7) refused\n' >&2; return 7; }
ERRLOG="$TMP/caller-stderr.log"

# LOUD: the caller opens run.log ONCE (as a shell does for `2>run.log`) and writes before
# and after the fetch — the shape a logging agent actually runs.
{
    echo "LINE-BEFORE-1" >&2
    echo "LINE-BEFORE-2" >&2
    KB_FETCH_LOUD=1 fetch_board_cards "https://api.example" tok 8 >/dev/null || true
    echo "LINE-AFTER" >&2
} 2>"$ERRLOG"
loud_exp="LINE-BEFORE-1
LINE-BEFORE-2
fetch_board_cards: page 1 read failed for board 8 (curl rc=7) — $(_kb_curl_reason 7)
LINE-AFTER
"
eq "loud: the lines written BEFORE the fetch are still there" "true" \
   "$(has $'LINE-BEFORE-1\nLINE-BEFORE-2' "$(cat "$ERRLOG")")"
eq "loud: curl's own stderr did not reach the caller" "false" \
   "$(has 'curl: (7) refused' "$(cat "$ERRLOG")")"
eq "loud: the log is exactly those four lines, in order" "${loud_exp}." "$(cat "$ERRLOG"; printf '.')"
eq "loud: byte count matches that content"  "$(printf '%s' "$loud_exp" | wc -c | tr -d ' ')" "$(_bytes "$ERRLOG")"
eq "loud: no NUL fill (a truncated-then-re-extended log)" "0" "$(_nuls "$ERRLOG")"

# QUIET (the default, board-snapshot's contract): the caller's lines are equally intact, and
# the same failure adds none of its own.
: > "$ERRLOG"
{
    echo "LINE-BEFORE-1" >&2
    echo "LINE-BEFORE-2" >&2
    fetch_board_cards "https://api.example" tok 8 >/dev/null || true
    echo "LINE-AFTER" >&2
} 2>"$ERRLOG"
quiet_exp=$'LINE-BEFORE-1\nLINE-BEFORE-2\nLINE-AFTER\n'
eq "quiet: the log is exactly the caller's own three lines" "${quiet_exp}." "$(cat "$ERRLOG"; printf '.')"
eq "quiet: byte count matches that content" "$(printf '%s' "$quiet_exp" | wc -c | tr -d ' ')" "$(_bytes "$ERRLOG")"
eq "quiet: no NUL fill"                     "0" "$(_nuls "$ERRLOG")"

unset -f _bytes _nuls
unset ERRLOG loud_exp quiet_exp

unset -f curl _stub_page_curl

# --- KB_CURL_MAX_TIME parity: kb_api and fetch_board_cards honor the SAME knob ---
# board-snapshot sets this knob ONCE at the top of the script so a slow/down API can
# never stall SessionStart, then reaches the board through BOTH lib fetchers. kb_api
# ignored it while fetch_board_cards honored it, so a single read was unbounded under
# a cap that read as global — reintroducing, via the sibling, the exact hang the cap
# exists to prevent. A caller cannot tell which fetcher it landed on, so the knob must
# mean the same thing in both. Keep these three assertions together: the parity IS the
# contract, and the unset case pins that existing callers are unaffected.
#
# argv is captured to a FILE, not a variable: kb_api runs curl inside "$(…)", so a
# stub-assigned array dies with that subshell and would assert nothing.
_argv_file="$TMP/curl-argv.txt"
curl() { printf '%s\n' "$@" > "$_argv_file"; _stub_curl_respond '{"data":[{"id":7}],"meta":{"last_page":1,"total":1}}' 200; }
_maxtime_arg() { grep -A1 -x -F -- '--max-time' "$_argv_file" 2>/dev/null | tail -1; }

KB_API="https://api.example"
KB_TOKEN=tok

: > "$_argv_file"
KB_CURL_MAX_TIME=5
kb_api GET /boards/8/preload.json >/dev/null 2>&1
eq "kb_api honors KB_CURL_MAX_TIME → curl gets --max-time 5"        "5" "$(_maxtime_arg)"

: > "$_argv_file"
KB_CURL_MAX_TIME=5
fetch_board_cards "https://api.example" tok 8 >/dev/null 2>&1
eq "fetch_board_cards honors the SAME knob (parity)"                "5" "$(_maxtime_arg)"

# kb_api_status is the THIRD fetcher. It was the sibling missed when kb_api was
# fixed — a parity claim covering two of three is just a wrong claim, and the
# caller cannot tell which of the three it reached. Assert all three or none.
: > "$_argv_file"
KB_CURL_MAX_TIME=5
kb_api_status GET /boards/8/preload.json >/dev/null 2>&1
eq "kb_api_status honors the SAME knob (third fetcher)"             "5" "$(_maxtime_arg)"

: > "$_argv_file"
unset KB_CURL_MAX_TIME
kb_api GET /boards/8/preload.json >/dev/null 2>&1
eq "kb_api without the knob → no --max-time (callers unchanged)"    ""  "$(_maxtime_arg)"

unset -f curl _maxtime_arg
unset KB_API KB_TOKEN _argv_file

# ---------------------------------------------------------------------------
echo "== kb_api: the request DID NOT COMPLETE vs the server ANSWERED non-2xx (card#6680) =="
# THE DEFECT THESE PIN. kb_api returned 1 for BOTH a transport failure (curl exited
# non-zero — the request may never have arrived, and a write it DID deliver may already be
# committed) and any completed non-2xx (403/404/422/500 — the server answered, so the
# outcome is KNOWN). One rc, two opposite epistemic states, and every caller buckets on
# `|| …`. Measured consequence: kbcard's restamp pass printed `HTTP 500 on PATCH …` and
# then, two lines later, `the request did not complete`.
#
# ⛔ ASSERT ON THE DISTINCTION, NOT ON "non-zero". Non-zero is what the two states already
# SHARED, so an `expect_rc … 1`-shaped check here could not have failed on the defect. Each
# case below compares its rc against the transport rc captured in the same run — which is
# what reds when the two collapse back into one value.
KB_API="https://api.example"
KB_TOKEN=tok
_api_err="$TMP/kb-api.err"

# --- 1. TRANSPORT FAILURE: curl exits non-zero, so nothing was read ---
# rc 7 is CURL's here, and is deliberately not what kb_api hands back: the contract says
# curl's rc is logged, never returned. If the two ever coincide it is a coincidence, and
# the assertion is on $KB_API_RC_TRANSPORT, never on a literal.
curl() { cat >/dev/null; return 7; }
rc_t=0; out_t="$(kb_api PATCH /tasks/9.json '{"a":1}' 2>"$_api_err")" || rc_t=$?
eq "transport failure → rc \$KB_API_RC_TRANSPORT"  "$KB_API_RC_TRANSPORT" "$rc_t"
eq "…and no body on stdout"                        ""    "$out_t"
eq "…and the diagnostic says curl failed"          "true" "$(case "$(cat "$_api_err")" in *'curl failed on PATCH /tasks/9.json'*) echo true ;; *) echo false ;; esac)"
# KB_HTTP is read from a call that is NOT inside a command substitution — see the
# subshell case at the end of this block for why that distinction is the whole reason
# the rc carries the signal at all.
KB_HTTP=stale
kb_api PATCH /tasks/9.json '{"a":1}' >/dev/null 2>&1 || true
eq "…and KB_HTTP is the 000 sentinel"              "000" "$KB_HTTP"

# --- 2. THE SERVER ANSWERED 500 ---
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":"server exploded"}' 500; }
rc_500=0; out_500="$(kb_api PATCH /tasks/9.json '{"a":1}' 2>"$_api_err")" || rc_500=$?
eq "a completed 500 → rc 1 (unchanged for every existing caller)" "1" "$rc_500"
eq "…and no body on stdout"                        ""     "$out_500"
eq "…and the diagnostic names the status"          "true" "$(case "$(cat "$_api_err")" in *'HTTP 500 on PATCH /tasks/9.json'*) echo true ;; *) echo false ;; esac)"
eq "⭐ 500 is DISTINGUISHABLE from the transport failure" "differ" \
   "$(if [[ "$rc_500" == "$rc_t" ]]; then echo same; else echo differ; fi)"
KB_HTTP=stale
kb_api PATCH /tasks/9.json '{"a":1}' >/dev/null 2>&1 || true
eq "…and KB_HTTP carries 500, not 000"             "500" "$KB_HTTP"

# --- 3. THE SERVER ANSWERED 404 — the common case, and an ANSWER, not an absence of one ---
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":"not found"}' 404; }
rc_404=0; kb_api GET /tasks/9.json >/dev/null 2>"$_api_err" || rc_404=$?
eq "a completed 404 → rc 1"                        "1" "$rc_404"
eq "⭐ 404 is DISTINGUISHABLE from the transport failure" "differ" \
   "$(if [[ "$rc_404" == "$rc_t" ]]; then echo same; else echo differ; fi)"
eq "…and the diagnostic names the status"          "true" "$(case "$(cat "$_api_err")" in *'HTTP 404 on GET /tasks/9.json'*) echo true ;; *) echo false ;; esac)"

# --- 4. A 2xx still succeeds, byte for byte ---
curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"data":{"id":9}}' 200; }
rc_200=0; out_200="$(kb_api GET /tasks/9.json 2>"$_api_err")" || rc_200=$?
eq "a 2xx → rc 0"                                  "0" "$rc_200"
eq "…with the response body on stdout"             '{"data":{"id":9}}' "$out_200"
eq "…and nothing on stderr"                        ""  "$(cat "$_api_err")"

# --- the rc is the channel BECAUSE the global cannot cross a command substitution ---
# `resp="$(kb_api …)" || …` is the caller shape this tree is built out of, and it runs
# kb_api in a SUBSHELL: KB_HTTP set in there is gone when the parent tests it. This is
# what makes "just read KB_HTTP" a non-answer for those callers, and the rc is asserted
# here so a future edit cannot quietly move the signal back onto the global.
#
# ⛔ THE OTHER HALF IS DELIBERATELY NOT ASSERTED. A companion
# `eq "KB_HTTP does NOT survive the caller's \$( … )" "pre-existing" "$KB_HTTP"` stood here
# and was a DECORATION: a command substitution is a subshell by the language's definition, so
# no edit to this repo's code can make an assignment inside one reach the parent — that check
# passes against kb_api, against a kb_api that never touches KB_HTTP, and against no kb_api at
# all. What this repo DOES own — that kb_api sets the global to the 000 sentinel on this path —
# can fail, and is already asserted at the top of this block off a call that is not wrapped in
# `$( … )`; restating it here would be a second copy of one assertion, not a second assertion.
curl() { cat >/dev/null; return 7; }
rc_sub=0; _ignored="$(kb_api GET /tasks/9.json 2>/dev/null)" || rc_sub=$?
eq "the rc crosses the caller's \$( … ) — the signal has to ride it" "$KB_API_RC_TRANSPORT" "$rc_sub"
# A property of the constant, not its value: 0 would read as success and 2 as a usage
# error in every CLI here, and 1 is the state it exists to be told apart from.
eq "the transport rc is none of 0, 1, 2"           "true" \
   "$(case "$KB_API_RC_TRANSPORT" in 0|1|2) echo false ;; *) echo true ;; esac)"

echo "-- kb_api_status: the SAME distinction, on the status line, at rc 0 --"
# The sibling. Its discriminator is the status line, so it needs no rc — and it must not
# grow one: dl-a1-register-field captures it with a BARE assignment under `set -e`, where
# any non-zero rc kills the script before the status is read. These two cases hold both
# halves: the states stay distinguishable AND the rc stays 0.
curl() { cat >/dev/null; return 7; }
KB_HTTP=stale
rc_st=0; st_out="$(kb_api_status GET /tasks/9.json)" || rc_st=$?
eq "transport failure → status line 000"           "000" "${st_out%%$'\n'*}"
eq "…at rc 0 (its callers' bare \$( … ) under set -e)" "0" "$rc_st"
kb_api_status GET /tasks/9.json >/dev/null 2>&1 || true
eq "…and KB_HTTP agrees with the status line"      "000" "$KB_HTTP"

curl() { _STUB_ARGS=("$@"); _stub_curl_respond '{"error":"server exploded"}' 500; }
rc_st5=0; st_out5="$(kb_api_status GET /tasks/9.json)" || rc_st5=$?
eq "a completed 500 → status line 500"             "500" "${st_out5%%$'\n'*}"
eq "⭐ …distinguishable from 000 without parsing a message" "differ" \
   "$(if [[ "${st_out5%%$'\n'*}" == "${st_out%%$'\n'*}" ]]; then echo same; else echo differ; fi)"
eq "…still at rc 0"                                "0" "$rc_st5"

unset -f curl
unset KB_API KB_TOKEN KB_HTTP _api_err out_t out_500 out_200 st_out st_out5 _ignored \
      rc_t rc_500 rc_404 rc_200 rc_sub rc_st rc_st5

# ---------------------------------------------------------------------------
echo "== kb_is_uint — the CANONICAL decimal spelling, leading zero refused (card#6912) =="
# WHY THE LEADING-ZERO CASES ARE THE POINT. Every adopter hands the value it accepts to bash
# arithmetic, and bash reads a leading-zero literal as BASE 8. Measured against the old
# `^[0-9]+$`: `kb_is_uint 010` said yes and `[[ 010 -eq 10 ]]` was then FALSE (010 is 8), and
# `kb_is_uint 08` said yes and the next `[[ 08 -gt 0 ]]` died with
# `[[: 08: value too great for base (error token is "08")` — a raw bash fault leaking out of a
# guard whose whole job was to prevent one. So these are not spelling nits: each is a value the
# predicate vouched for and the next line then got wrong or crashed on.
expect_rc "0 is a uint (posctl — the one spelling of zero)"  0 kb_is_uint "0"
expect_rc "1 is a uint (posctl)"                             0 kb_is_uint "1"
expect_rc "42 is a uint (posctl)"                            0 kb_is_uint "42"
expect_rc "100 is a uint (posctl — an interior zero is fine)" 0 kb_is_uint "100"
expect_rc "010 refused (bash reads it as 8, not 10)"         1 kb_is_uint "010"
expect_rc "08 refused (not even a legal octal literal)"      1 kb_is_uint "08"
expect_rc "007 refused"                                      1 kb_is_uint "007"
expect_rc "00 refused (a second spelling of zero)"           1 kb_is_uint "00"
expect_rc "0101 refused"                                     1 kb_is_uint "0101"
# The pre-existing contract, unchanged by the tightening — asserted HERE so a future widening
# of the pattern cannot quietly re-admit these while the leading-zero cases stay green.
expect_rc "empty refused"                                    1 kb_is_uint ""
expect_rc "no argument at all refused"                       1 kb_is_uint
expect_rc "non-numeric refused"                              1 kb_is_uint "abc"
expect_rc "a signed value is not a uint"                     1 kb_is_uint "+5"
expect_rc "a negative value is not a uint"                   1 kb_is_uint "-5"
expect_rc "a decimal is not a uint"                          1 kb_is_uint "1.0"
expect_rc "leading whitespace refused"                       1 kb_is_uint " 5"
expect_rc "trailing whitespace refused"                      1 kb_is_uint "5 "

echo "== kb_is_repo_slug — the bare <owner>/<name> predicate (card#8421) =="
# ⛔ A SHAPE TEST ALONE CANNOT DO THIS JOB, which is why the shape-only rows below are not the
# whole accept set. The value this predicate gates is spent TWICE, on both sides of ONE
# comparison: `bin/adopt-to-dl` interpolates it into the placeholder `pr_url` the card is
# STAMPED with, AND into the `source=` of the step-5 by-ref VERIFY. A spelling that survives
# here therefore derives the SAME garbage on both sides, so the verify passes VACUOUSLY and
# "adopted => correlatable" is certified by a check that could not have failed (canon #9) —
# while the bridge writeback and the reconcile, which derive the source through the server's
# own repoFromGitHubUrl, correlate the card to nothing.
#   * `git@github.com:acme/widget` — one slash, two non-empty parts, no whitespace, so a SHAPE
#     test alone accepts it (measured). It stamps `github.com/git@github.com:acme/widget/pull/0`,
#     whose capture is `git@github.com:acme/widget`; the verify then queries that same string.
#   * `acme/*` — same story, and the stored source is a literal `*` that names no repo.
#   * `acme/widget.git` — the one spelling that does NOT pass vacuously, and it is worse than a
#     refusal rather than better: repoFromGitHubUrl TRIMS the `.git`, so the card's derived
#     source is `acme/widget` while the verify queries `acme/widget.git` — it fails LOUD, AFTER
#     the card has already been stamped. Refusing before the write leaves nothing half-applied.
# The pair asserted here is the one `bin/promote-released-cards` applies to `.promote.source`
# (`src_charset_ok` plus its shape `case`) — the same value at the other end of the same
# correlation. That tool is a vendored standalone that must not source this lib, so the copy
# stands and the two must be kept in sync.
expect_rc "owner/name valid"          0 kb_is_repo_slug "owner/name"
expect_rc "mixed-case owner valid"    0 kb_is_repo_slug "AIMLA-org/platform"
expect_rc "no slash rejected"         1 kb_is_repo_slug "owner"
expect_rc "two slashes rejected"      1 kb_is_repo_slug "owner/name/extra"
expect_rc "full URL rejected"         1 kb_is_repo_slug "https://github.com/owner/name"
expect_rc "whitespace rejected"       1 kb_is_repo_slug "owner /name"
expect_rc "empty rejected"            1 kb_is_repo_slug ""
expect_rc "no argument at all rejected" 1 kb_is_repo_slug
expect_rc "empty owner rejected"      1 kb_is_repo_slug "/name"
expect_rc "empty name rejected"       1 kb_is_repo_slug "owner/"
expect_rc "scp-style remote rejected" 1 kb_is_repo_slug "git@github.com:acme/widget"
expect_rc "a .git suffix rejected"    1 kb_is_repo_slug "acme/widget.git"
# THE SUFFIX ARM IS CASE-INSENSITIVE, and the uppercase spellings are not a curiosity — they are
# the one input on which this predicate DISAGREED with its declared duplicate. `.git` is refused
# because the two derivations disagree about it (see the arm's own comment in the lib), and that
# disagreement is a property of the SUFFIX, not of its casing: GitHub's `<owner>/<name>` is
# case-insensitive, `repoFromGitHubUrl` is `/i` and trims `.GIT` too, so `acme/widget.GIT` stamps
# a card whose derived source is `acme/widget` and then verifies against `acme/widget.git` —
# LOUD, but only AFTER the counter is consumed and the card stamped, which is the exact
# half-applied write the arm exists to prevent. `bin/promote-released-cards`' copy lowercases
# before its own `case`, so it refused these all along; this predicate accepted them until
# card#8421's third review round, and § 3c of tests/promote-source-qualify-selftest.sh is what
# now holds the two accept sets to each other rather than leaving it to two files' comments to
# agree.
expect_rc "a .GIT suffix rejected"    1 kb_is_repo_slug "acme/widget.GIT"
expect_rc "a .Git suffix rejected"    1 kb_is_repo_slug "acme/widget.Git"
expect_rc "a glob is not a repo"      1 kb_is_repo_slug "acme/*"
expect_rc "a URL scheme rejected"     1 kb_is_repo_slug "ssh://git@github.com/acme/widget"
expect_rc "a colon is not in the set" 1 kb_is_repo_slug "acme:x/widget"
# CONTROLS — without these a predicate that refused EVERYTHING would pass every row above.
# Each is a spelling a real adoption or coverage read uses and must keep accepting.
expect_rc "control: a plain repo passes"    0 kb_is_repo_slug "acme/widget"
expect_rc "control: a dot inside a name"    0 kb_is_repo_slug "acme/widget.js"
expect_rc "control: underscore + hyphen"    0 kb_is_repo_slug "acme_org/my-repo"
expect_rc "control: digits either side"     0 kb_is_repo_slug "acme2/widget3"
# `.git` is refused by its own arm and NOT by the charset, so the two must stay distinguishable:
# a name that merely CONTAINS `.git` is legal and must still pass, or the suffix arm has quietly
# become a substring ban.
expect_rc "control: '.git' inside a name is not the suffix" 0 kb_is_repo_slug "acme/widget.gitignore"
expect_rc "control: '.GIT' inside a name is not the suffix" 0 kb_is_repo_slug "acme/widget.GITIGNORE"
expect_rc "control: an owner may end in .git-ish text"      0 kb_is_repo_slug "acme.github/widget"

echo "== kb_dl_num — strict (rejects non-DL loudly) =="
expect_out "bare int"                   "42"  kb_dl_num "42"
expect_out "DL-093 -> 93"               "93"  kb_dl_num "DL-093"
expect_out "lowercase dl- prefix"       "42"  kb_dl_num "dl-042"
expect_rc  "no digits rejected"         2     kb_dl_num "DL-"
expect_rc  "all-zeros rejected"         2     kb_dl_num "DL-0000"
expect_rc  "mixed junk rejected"        2     kb_dl_num "v2-DL-0042"
expect_rc  "over-6-digits rejected"     2     kb_dl_num "1234567"

echo "== kb_dl_canon — the ONE canonical stored form DL-NNNN =="
expect_out "pads to 4"                  "DL-0093"   kb_dl_canon "93"
expect_out "already-canonical token"    "DL-0093"   kb_dl_canon "DL-093"
expect_out "5-digit not truncated"      "DL-12345"  kb_dl_canon "12345"
expect_rc  "non-DL rejected"            2           kb_dl_canon "not-a-dl"

echo "== kb_dl_int_lenient — server canonicalize('dl') (strip non-digits, collapse zeros) =="
expect_out "bare int"                   "42"    kb_dl_int_lenient "42"
expect_out "DL-088 3-pad -> 88"         "88"    kb_dl_int_lenient "DL-088"
expect_out "DL-0192 4-pad -> 192"       "192"   kb_dl_int_lenient "DL-0192"
expect_out "lowercase dl- prefix"       "42"    kb_dl_int_lenient "dl-042"
expect_out "empty -> empty"             ""      kb_dl_int_lenient ""
expect_out "no digits -> empty"         ""      kb_dl_int_lenient "DL-"
expect_out "all-zeros -> 0"             "0"     kb_dl_int_lenient "DL-0000"
expect_out "multi-run strips all"       "20042" kb_dl_int_lenient "v2-DL-0042"

echo "== kb_by_ref_hit — a by-ref read has THREE outcomes: hit / absent / UNREADABLE =="
# ⛔ THE THIRD RC IS THE SUBJECT OF THIS BLOCK (card#10241). The predicate used to answer every
# body it could not read with a plain non-hit, and its own header ruled that disposition for
# every caller — "any jq/parse error is a non-hit (fail-closed)". That ruling was FALSE at the
# two dispositions in bin/dl-a1-register-field where a non-hit is the PASS condition ("after
# clear … empty", "zero residue"), so a 2xx from an SSO gateway printed a clean bill of health
# at exit 0. The distinction is now carried by the rc, and asserting the TRUTHINESS alone (what
# the previous cut of the malformed-JSON row did) cannot see it: `absent` and `unreadable` are
# both falsy, which is exactly the collapse.
eq "the unreadable rc is PINNED, and is neither answer" "5" "$KB_RC_BYREF_UNREADABLE"

# — READ, and it says so. These are the control for every unreadable row below: without them a
# predicate that answered UNREADABLE to everything would pass the whole block.
expect_rc "envelope: card present -> hit"        0 kb_by_ref_hit '{"data":[{"id":4020}]}'          4020
expect_rc "envelope: present among many"         0 kb_by_ref_hit '{"data":[{"id":4020},{"id":5}]}' 4020
expect_rc "envelope: different card -> ABSENT"   1 kb_by_ref_hit '{"data":[{"id":99}]}'            4020
expect_rc "envelope: empty data -> ABSENT"       1 kb_by_ref_hit '{"data":[]}'                     4020
expect_rc "bare array: present -> hit"           0 kb_by_ref_hit '[{"id":4020}]'                   4020
expect_rc "bare array: different -> ABSENT"      1 kb_by_ref_hit '[{"id":99}]'                     4020
expect_rc "bare empty array -> ABSENT"           1 kb_by_ref_hit '[]'                              4020

# — NOT READ. Every shape a 2xx can carry that is not a by-ref result, each named by its
# producer, because they do NOT all take one path inside the predicate and a single fixture
# would certify the others by association:
#   * the first three never reach a verdict at all — jq faults or produces no output;
#   * ⭐ the next five PARSE PERFECTLY. `jq -e`'s own status cannot see them: measured on jq 1.7
#     through the pre-change expression, `{"message":…}` — the API's (or a gateway's) JSON error
#     envelope — scored rc 1, byte-identical to the genuinely-empty `{"data":[]}` row above. So
#     the ENVELOPE is the tell, not jq's exit code: `.data` present AND an array, the same
#     separator fetch_board_cards measured against the live API.
U="$KB_RC_BYREF_UNREADABLE"
expect_rc "a gateway's HTML at 200 -> UNREADABLE"    "$U" kb_by_ref_hit '<html><body>502 Bad Gateway</body></html>' 4020
expect_rc "a TRUNCATED body -> UNREADABLE"           "$U" kb_by_ref_hit '{"data":[{"id":40'                          4020
expect_rc "an EMPTY body -> UNREADABLE"              "$U" kb_by_ref_hit ''                                           4020
expect_rc "⭐ a JSON ERROR envelope -> UNREADABLE"    "$U" kb_by_ref_hit '{"message":"session expired"}'              4020
expect_rc "a bare null -> UNREADABLE"                "$U" kb_by_ref_hit 'null'                                       4020
expect_rc "a bare string -> UNREADABLE"              "$U" kb_by_ref_hit '"no"'                                       4020
expect_rc "no data key at all -> UNREADABLE"         "$U" kb_by_ref_hit '{}'                                         4020
expect_rc "data: null -> UNREADABLE"                 "$U" kb_by_ref_hit '{"data":null}'                              4020
expect_rc "data is an OBJECT, not rows -> UNREADABLE" "$U" kb_by_ref_hit '{"data":{"id":4020}}'                      4020
# A row this predicate cannot identify makes the WHOLE answer unclassifiable — "absent" over it
# would be a claim about a population that was never read.
expect_rc "a row that is not an object -> UNREADABLE" "$U" kb_by_ref_hit '{"data":["4020"]}'                         4020
expect_rc "a row with no numeric id -> UNREADABLE"    "$U" kb_by_ref_hit '{"data":[{"name":"n"}]}'                   4020
# A card-id `--argjson` will not take is a CALLER fault, and it lands in the same arm rather than
# in a false "absent": nothing was read, which is the only true thing to say about it.
expect_rc "a non-JSON card-id -> UNREADABLE"         "$U" kb_by_ref_hit '{"data":[{"id":4020}]}'                     'not-an-id'
# — A COMPLETE JSON text FOLLOWED BY anything is not a by-ref result either. jq streams: it prints
# the first text's verdict and only then faults on what follows, so a reader that suppresses the
# fault holds a verdict — ABSENT for the first row, HIT for the second — about a body that is not
# JSON. The third row is the other form of the same hazard, one verdict per text; it guards the
# single-text rule itself, since a slurp that took `.[0]` without checking the length would pass
# the first two rows and answer HIT here.
expect_rc "a valid ABSENT body + trailing HTML -> UNREADABLE" "$U" kb_by_ref_hit '{"data":[]}<html>502</html>'           4020
expect_rc "a valid HIT body + trailing bytes -> UNREADABLE"   "$U" kb_by_ref_hit '{"data":[{"id":4020}]} garbage'        4020
expect_rc "two JSON texts -> UNREADABLE"                      "$U" kb_by_ref_hit '{"data":[{"id":4020}]}{"data":[]}'     4020

echo "== kb_by_ref_hit — KB_BY_REF_ROW_IDS names EVERY row a read result carries (card#10426) =="
# rc 1 answers "<card-id> is not in it", which a result naming ONLY A DIFFERENT CARD also answers —
# so a caller whose pass condition is "the ref resolves nothing" (bin/dl-a1-register-field's
# residue reads) read a leaked sentinel card as empty. The ids are the separator. Called directly,
# not through expect_rc, because the global does not cross a subshell.
kb_by_ref_hit '{"data":[{"id":4020},{"id":5}]}' 4020 || true
eq "a hit among many names ALL rows, in response order" "4020 5" "$KB_BY_REF_ROW_IDS"
kb_by_ref_hit '{"data":[{"id":99}]}' 4020 || true
eq "⭐ an ABSENT (rc 1) result naming another card still names it" "99" "$KB_BY_REF_ROW_IDS"
kb_by_ref_hit '[{"id":99},{"id":7}]' 4020 || true
eq "the bare-array shape names its rows too"      "99 7" "$KB_BY_REF_ROW_IDS"
kb_by_ref_hit '{"data":[]}' 4020 || true
eq "an empty result names nothing"                ""     "$KB_BY_REF_ROW_IDS"
# Reset on every call: a readable answer followed by an unreadable one must not keep the first
# answer's ids, or a caller would print a stale population beside the UNREADABLE rc.
kb_by_ref_hit '{"data":[{"id":99}]}' 4020 || true
kb_by_ref_hit '<html>502</html>' 4020 || true
eq "an UNREADABLE result clears the previous call's ids" "" "$KB_BY_REF_ROW_IDS"
kb_by_ref_hit '{"data":[{"id":99}]}' 4020 || true
kb_by_ref_hit '{"data":[]}' 4020 || true
eq "an empty result clears the previous call's ids" "" "$KB_BY_REF_ROW_IDS"

echo "== kb_jq_one — a filter over EXACTLY ONE JSON text, or nothing =="
expect_out "one text -> the filter's output"        '1'       kb_jq_one '{"a":1}'           '.a'
expect_rc  "one text -> rc 0"                       0         kb_jq_one '{"a":1}'           '.a'
expect_out "trailing bytes -> NOTHING printed"      ''        kb_jq_one '{"a":1}<html>'     '.a'
expect_rc  "trailing bytes -> rc 1"                 1         kb_jq_one '{"a":1}<html>'     '.a'
expect_out "two texts -> NOTHING printed"           ''        kb_jq_one '{"a":1} {"a":2}'   '.a'
expect_rc  "two texts -> rc 1"                      1         kb_jq_one '{"a":1} {"a":2}'   '.a'
expect_rc  "an empty input -> rc 1"                 1         kb_jq_one ''                  '.'
expect_rc  "a filter fault -> rc 1"                 1         kb_jq_one '{"a":1}'           '.a | error("x")'
expect_out "options before the filter reach jq"     '{"a":1}' kb_jq_one '{"a":1}'           -c '.'
expect_out "--argjson reaches the filter"           '7'       kb_jq_one 'null'              --argjson x 7 '$x'
expect_out "a filter ending in a # comment still closes" 'x'  kb_jq_one '1'                 -r '"x" # trailing comment'
expect_out "--arg reaches the filter"               'v'       kb_jq_one 'null'              -r --arg x v '$x'
# — Options outside -r -c --arg --argjson are REFUSED, not passed through: `-e` turns a clean
# `false`/`null` answer into rc 1 with no output (the "not one JSON text" signal this exists to
# keep unambiguous), and `-s` slurps a second time, so `.` is no longer what the filter expects.
expect_rc  "-e is refused -> rc 2 (caller fault)"   2         kb_jq_one 'false'             -e '.'
expect_out "-e is refused -> NOTHING printed"       ''        kb_jq_one '{"a":1}'           -e '.a'
expect_rc  "-s is refused -> rc 2 (caller fault)"   2         kb_jq_one '{"a":1}'           -s '.'
expect_out "-s is refused -> NOTHING printed"       ''        kb_jq_one '{"a":1}'           -s '.'

# ---------------------------------------------------------------------------
echo "== kb_require_value — a value-taking flag's PRESENCE is the dispatch signal =="
# The primitive behind card#5146. Consumers pass `"$1" "${2:-}"` from their arg loop, so
# this must reject BOTH an explicitly-empty value and a missing argument entirely — the two
# inputs that a later `[[ -n "$var" ]]` cannot tell apart from the flag being absent.
rc=0; err="$(kb_require_value --dl "" 2>&1)" || rc=$?
eq "empty value → rc 1"                    "1" "$rc"
eq "empty value names the flag"            "true" "$(case "$err" in *'--dl requires a non-empty value'*) echo true ;; *) echo false ;; esac)"
eq "diagnostic is prefixed with the prog"  "true" "$(case "$err" in "$KB_PROG:"*) echo true ;; *) echo false ;; esac)"

rc=0; kb_require_value --dl >/dev/null 2>&1 || rc=$?
eq "missing argument entirely → rc 1"      "1" "$rc"

rc=0; err="$(kb_require_value --dl "DL-7" 2>&1)" || rc=$?
eq "non-empty value → rc 0"                "0" "$rc"
eq "non-empty value is silent"             ""  "$err"

# Whitespace is a VALUE, not emptiness — this guard's job is presence-vs-absence only, and a
# domain-meaningless value stays the caller's validation to make (promote-released-cards, for
# one, normalizes whitespace and then rejects it with its own message).
rc=0; kb_require_value --dl " " >/dev/null 2>&1 || rc=$?
eq "whitespace-only value → rc 0 (not this guard's call)" "0" "$rc"

# ---------------------------------------------------------------------------
echo "== kb_owner_resolve — the seat's kanban user from the coord roster, per board instance, never guessed =="
# The seat → kanban user mapping lives ONLY in the coord roster: roster[].kanban_user_id is an
# object keyed by the board INSTANCE (the kanban host, as kb_url_host reads it out of $KB_API)
# whose value is that seat's kanban user id. Every refusal is paired with the reason it must NAME,
# and the happy case is the witness that the resolver resolves at all — without it, a resolver that
# refused everything would pass every row.
_oc="$TMP/owner-cfg"; mkdir -p "$_oc"
cat > "$_oc/ok.json" <<'JSON'
{"project":"acme","roster":[
 {"name":"builder","kanban_user_id":{"kanban.test":7,"elsewhere.test":70}},
 {"name":"reviewer","kanban_user_id":{"kanban.test":9}},
 {"name":"nofield"},
 {"name":"bare","kanban_user_id":7},
 {"name":"otherhost","kanban_user_id":{"elsewhere.test":4}},
 {"name":"zero","kanban_user_id":{"kanban.test":0}},
 {"name":"str","kanban_user_id":{"kanban.test":"7"}},
 {"name":"frac","kanban_user_id":{"kanban.test":7.5}},
 {"name":"float","kanban_user_id":{"kanban.test":7.0}},
 {"name":"float2","kanban_user_id":{"kanban.test":7.00}},
 {"name":"exp","kanban_user_id":{"kanban.test":1e2}},
 {"name":"neg","kanban_user_id":{"kanban.test":-7}}]}
JSON
printf '{"project":"acme","roster":[{"name":"float","kanban_user_id":{"kanban.test":7.0}}]}\n' > "$_oc/float-only.json"
printf '{"roster":[{"name":"builder","kanban_user_id":{"kanban.test":7}}]}\n'            > "$_oc/no-project.json"
printf '{"project":{"name":"acme"},"roster":[{"name":"builder","kanban_user_id":{"kanban.test":7}},{"name":"reviewer","kanban_user_id":{"kanban.test":9}}]}\n' > "$_oc/object-project.json"
printf '{"project":"acme/x","roster":[{"name":"builder","kanban_user_id":{"kanban.test":7}}]}\n' > "$_oc/slash-project.json"
printf '{"project":"acme","roster":{"name":"builder"}}\n'                                  > "$_oc/roster-object.json"
printf '{"project":"acme"}\n'                                                              > "$_oc/no-roster.json"
printf 'not json\n'                                                                        > "$_oc/not-json.json"
export KB_API="https://kanban.test/api/v3"

# owner_case <label> <expected-rc> <expected-uid> <why-needle> <COORD_CONFIG or -unset> <COORD_AGENT or -unset>
owner_case() {
    local label="$1" want_rc="$2" want_uid="$3" needle="$4" cfg="$5" seat="$6" got_rc=0
    if [[ "$cfg" == -unset ]]; then unset COORD_CONFIG; else export COORD_CONFIG="$cfg"; fi
    if [[ "$seat" == -unset ]]; then unset COORD_AGENT; else export COORD_AGENT="$seat"; fi
    kb_owner_resolve || got_rc=$?
    eq "$label → rc $want_rc"      "$want_rc"  "$got_rc"
    eq "$label → user '$want_uid'" "$want_uid" "$KB_OWNER_USER_ID"
    if [[ -n "$needle" ]]; then
        eq "$label → names why"    "true" "$(has "$needle" "$KB_OWNER_WHY")"
    else
        eq "$label → no reason"    "" "$KB_OWNER_WHY"
    fi
}
owner_case "a roster seat (witness)"     0 7 ""                                                 "$_oc/ok.json" builder
eq "…and names the seat and the board instance" "builder|kanban.test" "$KB_OWNER_SEAT|$KB_OWNER_HOST"
eq "…and spells the legacy tag it replaces, for the fallback read" "owner:acme/builder" "$KB_OWNER_TAG"
owner_case "another roster seat"         0 9 ""                                                 "$_oc/ok.json" reviewer
KB_API="https://kanban.elsewhere.test/api/v3" owner_case "a host that is only a SUFFIX of a key is not that instance" 1 "" \
    "has no \`kanban_user_id\` entry for this board instance ('kanban.elsewhere.test')"  "$_oc/ok.json" builder
KB_API="https://elsewhere.test/api/v3" owner_case "the SAME seat on another board instance → that instance's id" 0 70 "" "$_oc/ok.json" builder
KB_API="https://u:p@kanban.test:8443/api/v3" owner_case "the instance is the HOST: userinfo, port and path do not key it" 0 7 "" "$_oc/ok.json" builder
KB_API="" owner_case "no API base resolved → no instance to key by" 1 "" "no kanban API base is resolved" "$_oc/ok.json" builder
owner_case "COORD_CONFIG unset, no default file" 1 "" "COORD_CONFIG is unset and there is no readable coord config at the default path ($HOME/.config/coord/coordination.config.json)" -unset builder
owner_case "COORD_CONFIG empty, no default file" 1 "" "COORD_CONFIG is unset and there is no readable coord config at the default path" "" builder
owner_case "COORD_CONFIG missing file"   1 "" "is not a readable file"                           "$_oc/absent.json" builder
owner_case "COORD_CONFIG a directory"    1 "" "is not a readable file"                           "$_oc" builder
owner_case "COORD_CONFIG not JSON"       1 "" "is not a JSON object"                             "$_oc/not-json.json" builder
owner_case "COORD_AGENT unset"           1 "" "COORD_AGENT is unset"                             "$_oc/ok.json" -unset
owner_case "COORD_AGENT outside roster"  1 "" "COORD_AGENT 'ghost' is not a roster[].name"       "$_oc/ok.json" ghost
owner_case "roster not an array"         1 "" "COORD_AGENT 'builder' is not a roster[].name"     "$_oc/roster-object.json" builder
owner_case "roster absent"               1 "" "COORD_AGENT 'builder' is not a roster[].name"     "$_oc/no-roster.json" builder
owner_case "⭐ a seat with NO mapping fails loud, naming the missing field" 1 "" \
    "roster entry 'nofield' in the coord config ($_oc/ok.json) has no \`kanban_user_id\` object"  "$_oc/ok.json" nofield
eq "…and names the instance key it needs"  "true" "$(has '{"kanban.test": <kanban user id>}' "$KB_OWNER_WHY")"
eq "…and says nothing was guessed"         "true" "$(has 'no user is guessed' "$KB_OWNER_WHY")"
owner_case "a bare id not keyed by instance is not the mapping" 1 "" "has no \`kanban_user_id\` object" "$_oc/ok.json" bare
owner_case "a mapping for ANOTHER instance only → loud, naming this one" 1 "" \
    "has no \`kanban_user_id\` entry for this board instance ('kanban.test')"                 "$_oc/ok.json" otherhost
owner_case "id 0 is nobody"              1 "" 'kanban_user_id["kanban.test"] is 0, not a positive integer' "$_oc/ok.json" zero
owner_case "a string id is refused, not coerced" 1 "" 'kanban_user_id["kanban.test"] is "7", not a positive integer' "$_oc/ok.json" str
owner_case "a fractional id is refused"  1 "" 'kanban_user_id["kanban.test"] is 7.5, not a positive integer' "$_oc/ok.json" frac
owner_case "a negative id is refused"    1 "" 'kanban_user_id["kanban.test"] is -7, not a positive integer' "$_oc/ok.json" neg
# An integral value NOT written as plain digits (card#10868). The uid leaves the roster read as
# TEXT and is string-compared with the board's assignee, so under a jq that keeps a literal's
# spelling (1.7: `7.0` prints `7.0`) it must be REFUSED — accepted, the claim reads its own card
# `7` as another holder's and takes it over itself. Under a jq that renders it as digits (1.6:
# `7.0` → `7`) every reader sees `7` and the id resolves. Which jq this is decides the expected
# answer, read from jq itself; the invariant in both is that no uid other than plain digits leaves.
for _fl in 'float|7.0' 'float2|7.00' 'exp|1e2'; do
    _fs="${_fl%%|*}"; _fv="${_fl#*|}"; _fr="$(jq -c . <<<"$_fv")"
    if [[ "$_fr" =~ ^[1-9][0-9]*$ ]]; then
        owner_case "⭐ an integral $_fv that this jq writes as '$_fr' resolves to it" 0 "$_fr" "" "$_oc/ok.json" "$_fs"
    else
        owner_case "⭐ an integral $_fv that this jq writes as '$_fr' is refused, not coerced" 1 "" \
            "kanban_user_id[\"kanban.test\"] is $_fr, not a positive integer kanban user id written as plain digits" "$_oc/ok.json" "$_fs"
    fi
done
# The render inherits the same reading: a seat whose id is refused names no user.
export COORD_CONFIG="$_oc/float-only.json" KB_OWNER_HOST=kanban.test
if [[ "$(jq -c . <<<'7.0')" == 7 ]]; then
    eq "the holder render reads 7.0 as this jq does (7)" "seat 'float' (kanban user 7)" "$(_kb_owner_render 7)"
else
    eq "⭐ the holder render does not name a seat whose id is 7.0" "kanban user 7" "$(_kb_owner_render 7)"
fi
unset KB_OWNER_HOST
owner_case "no project: the ASSIGNEE still resolves (the project only spelled the retired tag)" 0 7 "" "$_oc/no-project.json" builder
eq "…and no legacy tag is spelled" "" "$KB_OWNER_TAG"
# The framework writes `project` either as a string or as {"name": …} (its _ownertag.py
# project_name() reads both), and the legacy tag it stamped used that name.
owner_case "project in the OBJECT form {name: …} resolves" 0 7 "" "$_oc/object-project.json" builder
eq "…and spells the legacy tag from project.name" "owner:acme/builder" "$KB_OWNER_TAG"
owner_case "a project carrying '/' resolves the user" 0 7 "" "$_oc/slash-project.json" builder
eq "…but spells no legacy tag (it could not be told apart)" "" "$KB_OWNER_TAG"

echo "== kb_coord_config_path — the ONE fallback, shared with kbcard's board→repo read =="
eq "COORD_CONFIG set → that path" "/x/y.json" "$(COORD_CONFIG=/x/y.json kb_coord_config_path)"
eq "COORD_CONFIG unset → the coord default" "$HOME/.config/coord/coordination.config.json" "$(unset COORD_CONFIG; kb_coord_config_path)"
mkdir -p "$HOME/.config/coord"; cp "$_oc/ok.json" "$HOME/.config/coord/coordination.config.json"
owner_case "COORD_CONFIG unset, the default file present → resolves" 0 7 "" -unset builder
rm -f "$HOME/.config/coord/coordination.config.json"
eq "the board→repo read uses the same resolver" "true" \
   "$(has 'cfg="$(kb_coord_config_path)"' "$(_fn_src "$HERE/../bin/kbcard" _kbc_board_repo)")"

echo "== kb_card_tags — the tag read =="
eq "kb_card_tags: a list"               '["a","b"]' "$(kb_card_tags '{"data":{"tags":["a","b"]}}')"
eq "kb_card_tags: no tags key is []"    '[]'        "$(kb_card_tags '{"data":{"id":1}}')"
eq "kb_card_tags: null tags is []"      '[]'        "$(kb_card_tags '{"data":{"tags":null}}')"
for _body in '{"ok":true}' '{"data":null}' '{"data":{"tags":false}}' '{"data":{"tags":{"0":"x"}}}' '{"data":{"tags":"x"}}' '<html>'; do
    eq "kb_card_tags: $_body is UNREADABLE (nothing)" "" "$(kb_card_tags "$_body")"
done

echo "== kb_owner_claim — assign the card to this seat's kanban user; warn, take and record over another holder =="
# kb_api_status is replaced by a STATEFUL fake for this block only (restored below): the card lives
# in a file, a 2xx PATCH merges into it (unless OW_APPLY=no — a 2xx the board did not apply), and a
# 2xx comment POST appends to its `comments` (unless OW_COMMENT_LANDS=no). A file, because every
# call runs inside a `$(…)`. The first read, the claim's read-back and the comment's read-back
# therefore all see what a real board would hold at that moment.
# Installed by renaming a copy rather than by a second `kb_api_status() {` in this file: the
# analyser would read that definition as the one every earlier call in this file reaches.
eval "_real_$(declare -f kb_api_status)"
_ow_log="$TMP/owner-write.log"; _ow_card="$TMP/owner-card.json"
_ow_errf="$TMP/owner-claim.err"; _ow_order="$TMP/owner-order.log"
_ow_stub() {
    printf '%s %s %s\n' "$1" "$2" "${3:-}" >> "$_ow_log"
    # THE ORDERING WITNESS: at the moment the assignment PATCH is ANSWERED, has the takeover warning
    # already been said? Read off the emitter's own output as it stands then, not reconstructed after.
    if [[ "$1" == PATCH ]]; then
        if command grep -q "owner TAKING" "$_ow_errf" 2>/dev/null; then echo warned >> "$_ow_order"; else echo silent >> "$_ow_order"; fi
    fi
    local http
    case "$1 $2" in
        "GET /tasks/1.json")
            printf '%s\n' "${OW_GET_HTTP:-200}"
            if [[ -n "${OW_GET_BODY:-}" ]]; then printf '%s' "$OW_GET_BODY"; else jq -c '{data: .}' "$_ow_card"; fi ;;
        "GET /tasks/1.json?trashed=1")
            printf '%s\n' "${OW_REREAD_HTTP:-200}"; jq -c '{data: .}' "$_ow_card" ;;
        "PATCH /tasks/1.json")
            http="${OW_PATCH_HTTP:-200}"
            if [[ "$http" == 2* && "${OW_APPLY:-yes}" != no ]]; then
                jq -c --argjson b "$3" '. + $b' "$_ow_card" > "$_ow_card.n" && mv "$_ow_card.n" "$_ow_card"
            fi
            printf '%s\n%s' "$http" "${OW_PATCH_BODY:-{\"data\":{\"id\":1\}\}}" ;;
        "POST /tasks/1/comments.json")
            http="${OW_COMMENT_HTTP:-201}"
            if [[ "$http" == 2* && "${OW_COMMENT_LANDS:-yes}" != no ]]; then
                jq -c --argjson b "$3" '.comments = ((.comments // []) + [{id: 55} + $b])' "$_ow_card" > "$_ow_card.n" && mv "$_ow_card.n" "$_ow_card"
            fi
            if [[ "$http" == 2* ]]; then printf '%s\n{"data":{"id":55}}' "$http"; elif [[ "$http" == 000 ]]; then printf '000\n'; else printf '%s\n{"message":"This action is unauthorized."}' "$http"; fi ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
eval "$(declare -f _ow_stub | sed '1s/^_ow_stub/kb_api_status/')"
# ow <card .data JSON> — run the claim against task 1 holding that card; sets _ow_reqs (the
# request log, one line per request) and _ow_after (the card as the board now holds it).
ow() {
    : > "$_ow_log"; : > "$_ow_errf"; : > "$_ow_order"; printf '%s' "$1" > "$_ow_card"
    kb_owner_claim 1 "task 1" 2>"$_ow_errf"
    _ow_reqs="$(cat "$_ow_log")"; _ow_after="$(jq -c . "$_ow_card")"; _ow_err="$(cat "$_ow_errf")"
}
# _ow_methods — just the method + path of each request, in order.
_ow_methods() { cut -d' ' -f1,2 <<<"$_ow_reqs"; }
export COORD_CONFIG="$_oc/ok.json" COORD_AGENT=builder

ow '{"id":1,"assigned_user_id":null,"tags":["x"]}'
eq "an unassigned card → read, PATCH {assigned_user_id} ALONE, read back" \
   $'GET /tasks/1.json \nPATCH /tasks/1.json {"assigned_user_id":7}\nGET /tasks/1.json?trashed=1 ' "$_ow_reqs"
eq "…the board now names this seat's user"        "7" "$(jq -r .assigned_user_id <<<"$_ow_after")"
eq "…the tags are untouched (no tag is written any more)" '["x"]' "$(jq -c .tags <<<"$_ow_after")"
eq "…and it says so, naming seat and user"        "true" "$(has "owner assigned: task 1 → seat 'builder' (kanban user 7) — read back" "$KB_OWNER_NOTE")"
eq "…with no takeover warning and no comment"     "false|0" "$(has 'TAKING' "$KB_OWNER_NOTE")|$(command grep -c '^POST' <<<"$_ow_reqs" || true)"

ow '{"id":1,"assigned_user_id":7,"tags":[]}'
eq "the SAME user already assigned → the read only, no write" "GET /tasks/1.json " "$_ow_reqs"
eq "…silently"                                    "" "$KB_OWNER_NOTE"

ow '{"id":1,"assigned_user_id":9,"tags":[]}'
eq "⭐ another SEAT's card → read, PATCH, read back, comment, read back" \
   $'GET /tasks/1.json\nPATCH /tasks/1.json\nGET /tasks/1.json?trashed=1\nPOST /tasks/1/comments.json\nGET /tasks/1.json?trashed=1' "$(_ow_methods)"
eq "…the card is TAKEN: it names this seat's user" "7" "$(jq -r .assigned_user_id <<<"$_ow_after")"
eq "…WARNING on stderr, naming the holder it replaces" "true" \
   "$(has "owner TAKING task 1 from seat 'reviewer' (kanban user 9) for seat 'builder' (kanban user 7)" "$_ow_err")"
eq "⭐ …and said BEFORE the assignment PATCH was answered, not after it" "warned" "$(cat "$_ow_order")"
eq "…and not repeated in the note the caller prints afterwards" "false" "$(has 'owner TAKING' "$KB_OWNER_NOTE")"
eq "…and a card comment naming the replaced assignee" "true" \
   "$(has "replaced the previous holder, seat 'reviewer' (kanban user 9)" "$(jq -r '.comments[0].content' <<<"$_ow_after")")"
eq "…said, with the comment id read back"         "true" "$(has 'owner comment 55 on task 1 records the replaced holder' "$KB_OWNER_NOTE")"

ow '{"id":1,"assigned_user_id":42,"tags":[]}'
eq "a PERSON's card (a user no roster seat maps) is taken too" "7" "$(jq -r .assigned_user_id <<<"$_ow_after")"
eq "…named by id, since no seat maps it"          "true" "$(has 'replaced the previous holder, kanban user 42.' "$(jq -r '.comments[0].content' <<<"$_ow_after")")"

ow '{"id":1,"assigned_user_id":null,"tags":["x","owner:other/reviewer"]}'
eq "no assignee but ANOTHER seat's legacy owner tag → taken, the tag named as the holder" "true" \
   "$(has 'replaced the previous holder, the legacy owner tag owner:other/reviewer' "$(jq -r '.comments[0].content' <<<"$_ow_after")")"
eq "…and the tag itself is left alone"            '["x","owner:other/reviewer"]' "$(jq -c .tags <<<"$_ow_after")"
ow '{"id":1,"assigned_user_id":null,"tags":["owner:acme/builder"]}'
eq "no assignee and THIS seat's own legacy tag → assigned, nothing to warn or record" "false|0" \
   "$(has 'TAKING' "$KB_OWNER_NOTE")|$(command grep -c '^POST' <<<"$_ow_reqs" || true)"
ow '{"id":1,"assigned_user_id":9,"tags":["owner:other/reviewer"]}'
eq "an assignee beats a legacy tag: the ASSIGNEE is the holder named" "true|false" \
   "$(has "seat 'reviewer' (kanban user 9)" "$_ow_err")|$(has 'owner:other/reviewer' "$_ow_err$KB_OWNER_NOTE")"
# THE PROJECT IS READ AS THE FRAMEWORK WRITES IT. With {"name": …}, this seat's own legacy tag is
# recognised as its own; with no readable project, no legacy tag can be told apart, so the fallback
# is SKIPPED rather than naming this seat's own tag as someone else's.
COORD_CONFIG="$_oc/object-project.json" ow '{"id":1,"assigned_user_id":null,"tags":["owner:acme/builder"]}'
eq "⭐ object-form project: this seat's OWN legacy tag is no holder — assigned, no warning, no comment" "7|false|0" \
   "$(jq -r .assigned_user_id <<<"$_ow_after")|$(has 'TAKING' "$_ow_err")|$(command grep -c '^POST' <<<"$_ow_reqs" || true)"
COORD_CONFIG="$_oc/object-project.json" ow '{"id":1,"assigned_user_id":null,"tags":["owner:acme/reviewer"]}'
eq "…while ANOTHER seat's tag under the same object-form project still is" "true" "$(has 'owner TAKING task 1 from the legacy owner tag owner:acme/reviewer' "$_ow_err")"
for _pc in no-project slash-project; do
    COORD_CONFIG="$_oc/$_pc.json" ow '{"id":1,"assigned_user_id":null,"tags":["owner:acme/builder"]}'
    eq "no readable project ($_pc): the tag fallback is SKIPPED — assigned, no warning, no comment" "7|false|0" \
       "$(jq -r .assigned_user_id <<<"$_ow_after")|$(has 'TAKING' "$_ow_err")|$(command grep -c '^POST' <<<"$_ow_reqs" || true)"
done

for _body in '{"ok":true}' '{"data":null}' '<html>'; do
    OW_GET_BODY="$_body" ow '{"id":1}'
    eq "unreadable card $_body → no write"        "GET /tasks/1.json " "$_ow_reqs"
    eq "…loudly"                                  "true" "$(has 'owner NOT assigned on task 1 — the card could not be read (HTTP 200)' "$KB_OWNER_NOTE")"
done
OW_GET_HTTP=403 ow '{"id":1,"assigned_user_id":null}'
eq "a REFUSED read → no write, naming the status" "GET /tasks/1.json |true" "$_ow_reqs|$(has 'could not be read (HTTP 403)' "$KB_OWNER_NOTE")"

COORD_AGENT=ghost ow '{"id":1,"assigned_user_id":null}'
eq "an unresolvable seat → no request at all"     "" "$_ow_reqs"
eq "…and the notice carries the resolver's reason" "true" "$(has "owner NOT assigned on task 1 — COORD_AGENT 'ghost' is not a roster[].name" "$KB_OWNER_NOTE")"
COORD_AGENT=nofield ow '{"id":1,"assigned_user_id":null}'
eq "⭐ a seat with no mapping → no request, the missing mapping NAMED" "|true" \
   "$_ow_reqs|$(has "has no \`kanban_user_id\` object" "$KB_OWNER_NOTE")"

OW_PATCH_HTTP=403 OW_PATCH_BODY='{"message":"This action is unauthorized."}' ow '{"id":1,"assigned_user_id":9}'
eq "a refused write → NOT assigned, with the status and the server's reason" "true" \
   "$(has 'owner NOT assigned on task 1 — HTTP 403, server said: {"message":"This action is unauthorized."}' "$KB_OWNER_NOTE")"
eq "…no read-back and NO comment claiming a takeover that did not happen" \
   $'GET /tasks/1.json\nPATCH /tasks/1.json' "$(_ow_methods)"
_ow_tok='owner-claim-token-10868-0123456789abcdef'
OW_PATCH_HTTP=500 OW_PATCH_BODY="{\"message\":\"Server Error: Authorization: Bearer $_ow_tok\"}" KB_TOKEN="$_ow_tok" ow '{"id":1,"assigned_user_id":null}'
eq "a reason echoing the bearer → quoted with the token masked" "true|false" \
   "$(has 'Authorization: Bearer ***' "$KB_OWNER_NOTE")|$(has "$_ow_tok" "$KB_OWNER_NOTE")"
unset _ow_tok
OW_PATCH_HTTP=000 OW_PATCH_BODY='' ow '{"id":1,"assigned_user_id":9}'
eq "a write that never completed is UNKNOWN, not refused, and records nothing" "true|0" \
   "$(has 'DID NOT COMPLETE' "$KB_OWNER_NOTE")|$(command grep -c '^POST' <<<"$_ow_reqs" || true)"
OW_APPLY=no ow '{"id":1,"assigned_user_id":9}'
eq "⭐ a 2xx the board did NOT apply → NOT assigned, from the READ-BACK" "true" \
   "$(has 'owner NOT assigned on task 1 — the write answered success and a re-read shows the card assigned to seat '"'"'reviewer'"'"' (kanban user 9)' "$KB_OWNER_NOTE")"
eq "…and no comment claims a takeover"            "0" "$(command grep -c '^POST' <<<"$_ow_reqs" || true)"
OW_REREAD_HTTP=500 ow '{"id":1,"assigned_user_id":9}'
eq "a read-back that measured nothing → UNVERIFIED, and the holder it may have replaced is named" "true|true" \
   "$(has 'owner assignment UNVERIFIED on task 1' "$KB_OWNER_NOTE")|$(has "seat 'reviewer' (kanban user 9) is NOT recorded" "$KB_OWNER_NOTE")"
OW_COMMENT_HTTP=403 ow '{"id":1,"assigned_user_id":9}'
eq "a refused comment → the card IS taken, and the line says the record was NOT posted" "7|true" \
   "$(jq -r .assigned_user_id <<<"$_ow_after")|$(has "owner comment NOT posted on task 1 — HTTP 403" "$KB_OWNER_NOTE")"
eq "…naming the holder only this line now records" "true" "$(has "seat 'reviewer' (kanban user 9)" "$(tail -n1 <<<"$KB_OWNER_NOTE")")"
OW_COMMENT_HTTP=000 ow '{"id":1,"assigned_user_id":9}'
eq "a comment POST that never completed → UNVERIFIED, not 'NOT posted'" "true|false" \
   "$(has 'owner comment UNVERIFIED on task 1 — the POST DID NOT COMPLETE' "$KB_OWNER_NOTE")|$(has 'comment NOT posted' "$KB_OWNER_NOTE")"
OW_COMMENT_LANDS=no ow '{"id":1,"assigned_user_id":9}'
eq "a 2xx comment absent on the re-read → NOT recorded, from the read-back" "true" \
   "$(has 'owner comment NOT posted on task 1 — the POST answered success and comment 55 is not on the card on a re-read' "$KB_OWNER_NOTE")"

# THE RELAY CONTRACT: hooks/agent-dispatch-card-start relays a kbcard line only when it starts with
# `kbcard: owner ` — so EVERY line this function says must carry `<prog>: owner `. Driven over the
# richest note (a takeover, recorded) and the poorest (a refusal), not asserted of one line.
for _case in '{"id":1,"assigned_user_id":9}' '{"id":1,"assigned_user_id":null}'; do
    ow "$_case"
    eq "every line said — the stderr warning and the note — carries the relay prefix [$_case]" "0" \
       "$(printf '%s\n%s\n' "$_ow_err" "$KB_OWNER_NOTE" | command grep -v '^$' | command grep -vc "^$(_kb_prog): owner " || true)"
done
# A CALLER CAN ROUTE THE WARNING: KB_OWNER_WARN names the function that says it (board-card-start
# passes its durable-log writer). It is called BEFORE the PATCH, and stderr then carries nothing.
_ow_hook() { printf 'HOOK %s\n' "$1" >> "$_ow_log"; }
KB_OWNER_WARN=_ow_hook ow '{"id":1,"assigned_user_id":9}'
eq "KB_OWNER_WARN: the caller's emitter gets the warning, BEFORE the PATCH, and stderr gets nothing" "GET|HOOK|PATCH|" \
   "$(cut -d' ' -f1 <<<"$_ow_reqs" | head -3 | paste -sd'|')|$_ow_err"
unset -f _ow_hook

eval "$(declare -f _real_kb_api_status | sed '1s/^_real_//')"
unset -f owner_case ow _ow_stub _ow_methods _real_kb_api_status
unset COORD_CONFIG COORD_AGENT KB_API _oc _body _case _pc _ow_log _ow_card _ow_reqs _ow_after _ow_errf _ow_err _ow_order

# ---------------------------------------------------------------------------
echo "== kb_card_pinned / kb_card_start_stage_verdict — the card-start invariants (card#9556) =="
# ONE owner for the two rules bin/board-card-start and `kbcard move --card-start` both apply, so
# the post-checkout mover and the dispatch hook cannot disagree about them. The rcs ARE the
# contract, so every one of them is driven here: pinned / not / NO VERDICT, and
# promote / HELD / left-alone.
_pin() { local rc=0; kb_card_pinned "$1" || rc=$?; echo "$rc"; }
eq "a non-empty block_reason is PINNED"               "0" "$(_pin '{"data":{"id":1,"block_reason":"waiting on ops"}}')"
eq "a no-automove TAG is PINNED"                      "0" "$(_pin '{"data":{"id":1,"tags":["fr","no-automove"]}}')"
eq "both at once is PINNED"                           "0" "$(_pin '{"data":{"id":1,"block_reason":"x","tags":["no-automove"]}}')"
eq "a plain card is NOT pinned"                       "1" "$(_pin '{"data":{"id":1,"tags":["fr","triaged"]}}')"
eq "block_reason null is NOT pinned"                  "1" "$(_pin '{"data":{"id":1,"block_reason":null}}')"
eq 'block_reason "" is NOT pinned'                    "1" "$(_pin '{"data":{"id":1,"block_reason":""}}')"
eq "a card carrying no tags key is NOT pinned"        "1" "$(_pin '{"data":{"id":1}}')"
eq "a tag that merely CONTAINS the word is not a pin" "1" "$(_pin '{"data":{"id":1,"tags":["no-automove-please"]}}')"
# ⭐ THE THIRD STATE, and the reason it is not a boolean: an unreadable body is NOT "not pinned".
# A guard that folded the two would move a card it never read.
eq "a body with no .data object → NO VERDICT"         "2" "$(_pin '{"ok":true}')"
eq "a null .data → NO VERDICT"                        "2" "$(_pin '{"data":null}')"
eq "a .data that is not an object → NO VERDICT"       "2" "$(_pin '{"data":[1,2]}')"
eq "an unparseable body → NO VERDICT"                 "2" "$(_pin '<html>502</html>')"
eq "an empty body → NO VERDICT"                       "2" "$(_pin '')"

_sv() { local rc=0; kb_card_start_stage_verdict "$@" || rc=$?; echo "$rc"; }
#                                                          <cur> <backlog> <prioritized> <held>
eq "Backlog → PROMOTE"                                "0" "$(_sv 81 81 82 83)"
eq "Prioritized → PROMOTE"                            "0" "$(_sv 82 81 82 83)"
eq "Held → the CALLER's own signal decides (rc 2)"    "2" "$(_sv 83 81 82 83)"
eq "⭐ In Progress → LEFT ALONE"                       "1" "$(_sv 49 81 82 83)"
eq "⭐ Shipped → LEFT ALONE (the card#9556 arm)"       "1" "$(_sv 51 81 82 83)"
eq "⭐ Released → LEFT ALONE"                          "1" "$(_sv 52 81 82 83)"
eq "⭐ Won't-Do → LEFT ALONE"                          "1" "$(_sv 60 81 82 83)"
eq "a stage the policy does not name → LEFT ALONE"    "1" "$(_sv 999 81 82 83)"
# A board need not have a Held column, and a card whose stage could not be read is not startable.
eq "no held column: no card is ever HELD"             "1" "$(_sv 83 81 82 '')"
eq "an empty current stage → LEFT ALONE"              "1" "$(_sv '' 81 82 83)"
unset -f _pin _sv

# ---------------------------------------------------------------------------
echo "== kb_stage_write: kb_api's rc contract, plus the refusal render (card#9777) =="
# Called in THIS shell (never through `$(…)`) so KB_HTTP and the stub's argv are readable after the
# call — the same reason board-card-start calls it that way. The per-site render is proven at each
# mover's own selftest; this block pins the primitive's contract those arms rely on.
reset_env
KB_API="https://kanban.test/api/v3"; KB_TOKEN="sw-token-0123456789abcdef"
SW_LOGF="$TMP/sw-failures.log"; SW_OUT="$TMP/sw.out"; SW_ERR="$TMP/sw.err"
SW_REFUSAL="{\"error\":\"parent has open legs\",\"open_legs\":[123,456],\"debug\":{\"authorization\":\"Bearer $KB_TOKEN\"}}"
SW_LINE='kb-board-lib-selftest: PATCH /tasks/5.json answered HTTP 422, server said: {"error":"parent has open legs","open_legs":[123,456],"debug":{"authorization":"Bearer ***"}}'
_sw() { rc=0; : > "$SW_LOGF"; KB_LOG_FILE="$SW_LOGF" kb_stage_write PATCH /tasks/5.json '{"workflow_stage_id":51}' >"$SW_OUT" 2>"$SW_ERR" || rc=$?; }

# curl runs inside kb_api's own `$(…)`, so its argv is written to a FILE — an array assigned there
# dies with that subshell, and an absence asserted over it would be vacuous.
SW_ARGV="$TMP/sw.argv"
curl() { _STUB_ARGS=("$@"); printf '%s\n' "$@" > "$SW_ARGV"; _stub_curl_respond '{"data":{"id":5,"workflow_stage_id":51}}' 200; }
: > "$SW_ARGV"
_sw
eq "2xx → rc 0, the body on stdout, nothing on stderr" \
   '0|{"data":{"id":5,"workflow_stage_id":51}}|' "$rc|$(cat "$SW_OUT")|$(cat "$SW_ERR")"
eq "2xx → it is a PATCH carrying the stage body (witness: argv was captured)" "true|true" \
   "$(has_line 'PATCH' "$(cat "$SW_ARGV")")|$(has_line '{"workflow_stage_id":51}' "$(cat "$SW_ARGV")")"
eq "2xx → the token is NOT in curl's argv (it rides stdin)" "false" "$(has "$KB_TOKEN" "$(cat "$SW_ARGV")")"

curl() { _STUB_ARGS=("$@"); _stub_curl_respond "$SW_REFUSAL" 422; }
_sw
eq "422 → rc 1 (the server answered), nothing on stdout" "1|" "$rc|$(cat "$SW_OUT")"
eq "422 → stderr is EXACTLY the one render line"         "$SW_LINE" "$(cat "$SW_ERR")"
eq "422 → KB_HTTP carries the status to the caller's shell" "422" "$KB_HTTP"
eq "422 → the durable log records it with the token masked" "true|false" \
   "$(has 'PATCH /tasks/5.json HTTP-422 {"error":"parent has open legs"' "$(cat "$SW_LOGF")")|$(has "$KB_TOKEN" "$(cat "$SW_LOGF")")"
# The caller's own knobs do not change the render: ERRBODY would print the body a second time and
# QUIET would drop the render — kb_stage_write shadows both for its one call.
KB_API_ERRBODY=1 _sw
eq "422 under the caller's KB_API_ERRBODY=1 → still exactly the one line" "$SW_LINE" "$(cat "$SW_ERR")"
KB_API_QUIET=1 _sw
eq "422 under the caller's KB_API_QUIET=1 → still rendered"               "$SW_LINE" "$(cat "$SW_ERR")"
# ⛔ CONTROL for the mask on the log: kb_api under ERRBODY with the SAME body puts the token nowhere
# either — and the bare body really does carry it, so the two absences above are measurements.
eq "control: the stub's body really carries the token" "true" "$(has "$KB_TOKEN" "$SW_REFUSAL")"
rc=0; KB_API_ERRBODY=1 KB_LOG_FILE="$SW_LOGF" kb_api PATCH /tasks/5.json '{}' >/dev/null 2>"$SW_ERR" || rc=$?
eq "kb_api's own ERRBODY echo masks the token too" "1|false|true" \
   "$rc|$(has "$KB_TOKEN" "$(cat "$SW_ERR")")|$(has 'Bearer ***' "$(cat "$SW_ERR")")"

curl() { cat >/dev/null; return 7; }
_sw
eq "transport → rc \$KB_API_RC_TRANSPORT, not 1" "$KB_API_RC_TRANSPORT" "$rc"
eq "transport → kb_api's own line, and NO render (no answer was read)" "true|false" \
   "$(has 'curl failed on PATCH /tasks/5.json' "$(cat "$SW_ERR")")|$(has 'answered' "$(cat "$SW_ERR")")"
eq "transport → KB_API_ERR_RESP holds no earlier call's body" "" "$KB_API_ERR_RESP"
unset -f curl _sw
unset SW_LOGF SW_OUT SW_ERR SW_REFUSAL SW_LINE SW_ARGV
reset_env

# ---------------------------------------------------------------------------
echo "== kb_token_file_read: the token a tool holds IS the token on the wire (card#9777) =="
# kb_mask_token masks the LITERAL token, so it is only as good as the equality between KB_TOKEN
# and the bytes a server can echo back. `$(cat …)` alone strips trailing LF and nothing else: a
# CRLF token file (normal on Windows/Git-Bash) read as `tok\r`; curl drops that CR from a `-H @-`
# header line, so auth worked, and a server echoing the header returned the token WITHOUT it —
# the mask missed and the bearer reached stderr and the durable log (MEASURED against a
# header-echoing server behind real curl 8.5). A trailing space/tab is SENT by curl, and a server
# trims it as header whitespace (RFC 9110 §5.5) before echoing — the same miss.
_tfr() { # <file-content> — kb_token_file_read's value, %q-quoted so a stray byte is visible
    local v="__untouched__"; printf '%s' "$1" > "$TMP/tfr.token"
    kb_token_file_read v "$TMP/tfr.token" || { echo "rc=$?"; return 0; }
    printf '%q' "$v"
}
eq "a CRLF file → the bare token"                       "tok123"          "$(_tfr $'tok123\r\n')"
eq "trailing spaces/tab → the bare token"               "tok123"          "$(_tfr $'tok123 \t \n')"
eq "several trailing newlines → the bare token"         "tok123"          "$(_tfr $'tok123\n\n\n')"
eq "no terminator at all → unchanged"                   "tok123"          "$(_tfr 'tok123')"
eq "an INTERIOR CR is kept (trailing is the whole rule)" "$'tok\r123'"   "$(_tfr $'tok\r123\n')"
eq "LEADING whitespace is kept"                         "\\ tok123"       "$(_tfr $' tok123\n')"
_tfr_v="__untouched__"; rc=0; kb_token_file_read _tfr_v "$TMP/no-such.token" || rc=$?
eq "an unreadable file → rc 1 and the caller's var untouched" "1|__untouched__" "$rc|$_tfr_v"
reset_env
printf 'tok123\r\n' > "$TMP/crlf.token"
kb_read_token "$TMP/crlf.token"
eq "kb_read_token over a CRLF file → KB_TOKEN is the bare token" "tok123" "$(printf '%q' "$KB_TOKEN")"
# A folder passes the shell's -r test, so each reader has to tell it from a file on its own.
reset_env; mkdir -p "$TMP/dir.token"; rc=0; kb_read_token "$TMP/dir.token" || rc=$?
eq "kb_read_token over a folder → rc 1, no token and no path published" "1||" "$rc|${KB_TOKEN:-}|${KB_TOKEN_FILE:-}"
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo "export KBCARD_TOKEN_FILE=\"$TMP/dir.token\""; } > "$TMP/.kanban-dirtok-board.env"
rc=0; msg="$(kb_load_config dirtok 2>&1)" || rc=$?
eq "kb_load_config over a folder → rc 2, naming the path" "2|$(_kb_prog): token file not readable: $TMP/dir.token" "$rc|$msg"
rc=0; kb_load_config dirtok --no-token 2>/dev/null || rc=$?
eq "  --no-token → rc 0: a token that is never sent blocks nothing" "0" "$rc"
rc=0; kb_resolve_env "$TMP/.kanban-dirtok-board.env" 2>/dev/null || rc=$?
eq "kb_resolve_env over a folder → rc 0, the path published" "0|$TMP/dir.token" "$rc|${KB_TOKEN_FILE:-}"
ln -s "$TMP/dir.token" "$TMP/dirlink.token"
rc=0; kb_read_token "$TMP/dirlink.token" || rc=$?
eq "kb_read_token over a link to a folder → rc 1" "1" "$rc"
# Anything else that can be read stays a token file.
reset_env; rc=0; kb_read_token <(printf 'piped-token\n') || rc=$?
eq "kb_read_token over a pipe → rc 0, the token" "0|piped-token" "$rc|${KB_TOKEN:-}"
reset_env
echo 'export KBCARD_API="https://kanban.test/api/v3"' > "$KANBAN_HOST_ENV"
{ echo 'KB_BOARD_ID=42'; echo 'export KBCARD_TOKEN_FILE=/dev/stdin'; } > "$TMP/.kanban-pipetok-board.env"
rc=0; kb_load_config pipetok < <(printf 'piped-token\n') 2>/dev/null || rc=$?
eq "kb_load_config over /dev/stdin on a pipe → rc 0, the token" "0|piped-token" "$rc|${KB_TOKEN:-}"
# kb_load_config's own read goes the same way (it used to `cat` the file itself).
reset_env
{ echo 'export KBCARD_API="https://kanban.test/api/v3"'; echo "export KBCARD_TOKEN_FILE=\"$TMP/crlf.token\""; } > "$KANBAN_HOST_ENV"
echo 'KB_BOARD_ID=42' > "$TMP/.kanban-crlf-board.env"
rc=0; kb_load_config crlf 2>/dev/null || rc=$?
eq "kb_load_config over a CRLF token file → rc 0, the bare token" "0|tok123" "$rc|$(printf '%q' "${KB_TOKEN:-}")"
unset -f _tfr; unset _tfr_v

echo "== a CRLF / trailing-space token file + a header-echoing server: the echo is MASKED (card#9777) =="
# The stub is the server behind curl: it reads the header line curl was fed on stdin, drops the
# trailing CR curl drops and the trailing whitespace the server trims (both measured above), and
# echoes what is left in a 500 body — so the token in the body is the one that reached the server,
# not the one the tool happens to hold. Watched LEAK on the pre-fix lib (a373666) for the CRLF file.
reset_env
KB_API="https://kanban.test/api/v3"
CE_LOG="$TMP/crlf-echo.log"; CE_ERR="$TMP/crlf-echo.err"; CE_SEEN="$TMP/crlf-echo.seen"
curl() {
    local h; h="$(cat)"; h="${h%"${h##*[!$' \t\r']}"}"; printf '%s' "$h" > "$CE_SEEN"
    _stub_curl_respond "{\"message\":\"Server Error\",\"headers\":{\"authorization\":\"${h#Authorization: }\"}}" 500
}
for _ce in 'CRLF' 'trailing-space'; do
    case "$_ce" in
        CRLF)           printf 'crlf-echo-token-9777-abcdef\r\n'   > "$TMP/ce.token" ;;
        trailing-space) printf 'crlf-echo-token-9777-abcdef  \n'   > "$TMP/ce.token" ;;
    esac
    kb_read_token "$TMP/ce.token"
    : > "$CE_LOG"; : > "$CE_SEEN"; rc=0
    KB_LOG_FILE="$CE_LOG" kb_stage_write PATCH /tasks/5.json '{"workflow_stage_id":51}' >/dev/null 2>"$CE_ERR" || rc=$?
    eq "$_ce: rc 1, the refusal rendered and logged (positive control)" "1|true|true" \
       "$rc|$(has 'answered HTTP 500' "$(cat "$CE_ERR")")|$(has 'PATCH /tasks/5.json HTTP-500' "$(cat "$CE_LOG")")"
    eq "$_ce: control — the server really saw, and echoed, the bare token" "true" \
       "$(has 'Bearer crlf-echo-token-9777-abcdef' "$(cat "$CE_SEEN")")"
    eq "$_ce: masked IN PLACE on stderr and in the log" "true|true" \
       "$(has '"Bearer ***"' "$(cat "$CE_ERR")")|$(has '"Bearer ***"' "$(cat "$CE_LOG")")"
    eq "$_ce: the token is NOT on stderr"          "false" "$(has 'crlf-echo-token-9777-abcdef' "$(cat "$CE_ERR")")"
    eq "$_ce: the token is NOT in the durable log" "false" "$(has 'crlf-echo-token-9777-abcdef' "$(cat "$CE_LOG")")"
done
unset -f curl

echo "== a token file with several lines: every part that curl sends is masked =="
# curl reads the header text line by line. Measured with curl 8.5: it cuts a line at a CR, sends the
# first line as the bearer, sends a later line when it holds a `:` with text on both sides or ends in
# a `;`, and drops the rest.
curl() {
    local l first=1; : > "$CE_SEEN"
    while IFS= read -r l; do
        l="${l%%$'\r'*}"
        if [[ -n "$first" || "$l" == ?*:*[![:space:]]* ]]; then printf '%s\n' "$l"
        elif [[ "$l" == ?*\; ]]; then printf '%s:\n' "${l%;}"
        fi
        first=""
    done >> "$CE_SEEN"
    _stub_curl_respond "$(jq -Rs '{message: "Server Error", sent: split("\n")}' "$CE_SEEN")" 500
}
_ml_leg() {   # <file text> <what the server saw, joined by |> <secret that may not be shown>...
    local text="$1" seen="$2" shown part leaks="" label; shift 2
    label="$(printf '%q' "$text")"
    printf '%s' "$text" > "$TMP/ce.token"; kb_read_token "$TMP/ce.token"; : > "$CE_LOG"; rc=0
    KB_LOG_FILE="$CE_LOG" kb_stage_write PATCH /tasks/5.json '{"workflow_stage_id":51}' >/dev/null 2>"$CE_ERR" || rc=$?
    eq "$label: control: what the server saw" "$seen" "$(paste -sd'|' "$CE_SEEN")"
    shown="$(cat "$CE_ERR" "$CE_LOG")"
    for part in "$@"; do [[ "$(has "$part" "$shown")" == false ]] || leaks+="[$part]"; done
    eq "$label: rc 1, the answer is on stderr and in the log, without what was sent" "1|true|true|" \
       "$rc|$(has 'Server Error' "$(cat "$CE_ERR")")|$(has 'Server Error' "$(cat "$CE_LOG")")|$leaks"
}
_ml='Authorization: Bearer ml-tok-16'
_ml_leg $'ml-tok-16\n# note\n'             "$_ml"                      ml-tok-16
_ml_leg $'ml-tok-16\r\n# note\r\n'         "$_ml"                      ml-tok-16
_ml_leg $'ml-tok-16\r# note'               "$_ml"                      ml-tok-16
_ml_leg $'ml-tok-16 \n\n# note\n'          "$_ml "                     ml-tok-16
_ml_leg $'ml-tok-16\n# old: spare-tok-2\n' "$_ml|# old: spare-tok-2"   ml-tok-16 spare-tok-2
_ml_leg $'ml-tok-16\nspare-tok-2;\n'       "$_ml|spare-tok-2:"         ml-tok-16 spare-tok-2
_ml=""; kb_mask_token _ml $'ml-tok-16\n# note\nl: k' 'see # note, ml-tok-16'
eq "a line that is not sent is left, and a short part of a later line does not break up the bearer" 'see # note, ***' "$_ml"
unset -f curl _ml_leg
unset CE_LOG CE_ERR CE_SEEN _ce _ml
reset_env

_summary "kb-board-lib-selftest"
