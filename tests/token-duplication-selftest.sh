#!/usr/bin/env bash
# token-duplication-selftest.sh — the duplicate-kanban-token leg of
# bin/agent-board-toolkit-runtime-check (card#8376, roundtable 336).
#
# WHAT IT IS FOR. The coord-store rung (card#7316) let a seat stop keeping a second plaintext
# copy of its kanban token; it does not DELETE the copy an operator already minted, and until
# this leg existed nothing on the box could see one. A detector that cannot tell the two states
# apart — the same credential in two files, versus two different live credentials — is
# decoration, so both are driven here, each against a control that fires the other way.
#
# ⛔ THE LEAK CONTROL IS THE POINT OF THIS FILE, not a nicety. A duplicate detector is by
# construction the one instrument that resolves two credentials at once, so the firing run is
# driven with a KNOWN planted token value and the tool's whole stdout+stderr is searched for it —
# and for its sha256, which is the value the leg actually compares. Both searches are preceded by
# a positive control proving the search finds that string when it IS present, because an
# absence-only assertion certifies whatever replaces it.
#
# THE MIRROR PARITY BLOCK at the end is the other half. runtime-check must not source
# `_kb-board-lib.sh` (it judges it), so the store rung and its two helpers are duplicated inside
# it — guarded duplication, per docs/CONSOLIDATION-PLAN.md § Stage D. This file EXTRACTS those
# functions and drives them row-by-row against the lib's originals, and EXITS 1 if it cannot
# extract one, so a rename reds the build instead of silently retiring the comparison. A drifted
# mirror resolves a different file than the tools do, and then the leg above reports a duplicate
# that is not there, or misses the one that is.
#
# Network-free. Every case runs under a scratch HOME with a PATH carrying no toolkit tool, so the
# PATH-topology legs of the check contribute their own warn and rc 0 — every rc 1 below is this
# leg's verdict and nothing else's.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
CHECK="$HERE/../bin/agent-board-toolkit-runtime-check"
LIB="$HERE/../bin/_kb-board-lib.sh"
_need -x "$CHECK"
_need -r "$LIB"

# `_adopt_fn <src> <name>` — the sed-extract-or-exit-1 this file drives five functions of $CHECK
# through — lives in `_selftest-prelude.sh`, sourced above. It was defined HERE first and that
# was the sixth hand-spelling of one extraction primitive in this suite; a helper every selftest
# already sources is where one spelling of it can actually be shared.

_mktmp_scratch
SEAT="$TMP/home"

# reset_seat — an empty scratch HOME. Every case builds the seat it means to measure; a fixture
# left over from the case above is how a green run stops being about the case it names.
reset_seat() {
    rm -rf "$SEAT"
    mkdir -p "$SEAT/.config/coord"
}

# run_check [args...] -> RC, OUT (stdout AND stderr, which is what an operator reads)
run_check() {
    RC=0
    OUT="$(HOME="$SEAT" PATH="${STUB_PATH:-}/usr/bin:/bin" env -u KBCARD_TOKEN_FILE -u COORD_CREDENTIALS \
           -u KANBAN_HOST_ENV "$CHECK" "$@" 2>&1)" || RC=$?
}

FAKE='FAKETOKEN-c8376-planted-do-not-leak-8f3a2b1c'
HOSTNAME_FIXTURE='board.invalid'   # kb_require_known_api_host needs a declared host to match
OTHER='OTHERTOKEN-c8376-planted-second-credential-4d5e6f'

# THE LEAK NEEDLE IS THE TOOL'S OWN DIGEST FUNCTION, NOT A SECOND SPELLING OF IT. This value is
# the search string of the canon #20 absence assertions below, so it has to be the string the
# tool would actually emit if it leaked — and identity here is NOT the raw bytes: `_rc_digest`
# normalises trailing newlines, because that is what every reader of a token file sees through
# `$(cat …)`. A `printf … | sha256sum` here computed a needle over the RAW bytes and therefore a
# string the tool cannot print on ANY input, which left both absence rows searching for nothing
# and their positive controls proving only that `has` works — measured: a mutant interpolating
# the compared digest into the ✗ message leaked it with this file at rc 0 / 0 FAIL. So the needle
# is derived by ADOPTING `_rc_digest` out of the bin, the same way the mirror-parity block adopts
# the store rung: one definition of the identity, two callers, and a rename reds the build.
_adopt_fn "$CHECK" _rc_digest
printf '%s\n' "$FAKE" > "$TMP/needle.token"
FAKE_DIGEST="$(_rc_digest "$TMP/needle.token")"
[[ "${#FAKE_DIGEST}" -eq 64 ]] || { echo "selftest: _rc_digest produced no needle (got [$FAKE_DIGEST])" >&2; exit 1; }

mk_board() { # <name> [token file path]
    printf 'export KB_BOARD_ID=%s\n' "$((RANDOM % 900 + 100))" > "$SEAT/.kanban-$1-board.env"
    [ "$#" -lt 2 ] || printf 'export KBCARD_TOKEN_FILE="%s"\n' "$2" >> "$SEAT/.kanban-$1-board.env"
}
mk_store() { # <token file path>
    printf '[kanban]\napi_token_file = %s\n' "$1" > "$SEAT/.config/coord/credentials.ini"
}

echo "== control: ONE token file, one board → green and silent =="
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
mk_board dev "$SEAT/.kanban-dev-token"
run_check
eq "single source → rc 0"                    "0"     "$RC"
eq "  …and says so"                          "true"  "$(has 'one kanban token file resolves' "$OUT")"
eq "  …with no duplicate finding"            "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and no second-credential finding"     "false" "$(has 'SECOND kanban credential' "$OUT")"

echo "== control: two declarations naming the SAME file are ONE credential =="
# The host env and the board env both name it, and a symlink alias names it a third time. A
# check keyed on declarations rather than on the resolved file reports a duplicate here.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
ln -s "$SEAT/.kanban-dev-token" "$SEAT/.kanban-alias-token"
printf 'export KBCARD_TOKEN_FILE="%s"\n' "$SEAT/.kanban-alias-token" > "$SEAT/.kanban-host.env"
mk_board dev "$SEAT/.kanban-dev-token"
run_check
eq "same file under two names → rc 0"        "0"     "$RC"
eq "  …no duplicate invented"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"

echo "== control: two declarations naming one file through a HARD LINK are ONE credential =="
# The symlink case above is settled by `readlink -f`; a hard link is not. Each name of a
# hard-linked file HAS its own canonical path, so an identity keyed on the path text reads one
# inode as two files with equal digests and issues a keep-one-DELETE-the-other verdict over a
# single credential — deleting either name changes nothing about how many this seat carries.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
if ln "$SEAT/.kanban-dev-token" "$SEAT/.kanban-hard-token" 2>/dev/null; then
    printf 'export KBCARD_TOKEN_FILE="%s"\n' "$SEAT/.kanban-hard-token" > "$SEAT/.kanban-host.env"
    mk_board dev "$SEAT/.kanban-dev-token"
    run_check
    eq "one inode under two names → rc 0"    "0"     "$RC"
    eq "  …no duplicate invented"            "false" "$(has 'DUPLICATE kanban token' "$OUT")"
    eq "  …and both declarations are credited" "true" "$(has "$SEAT/.kanban-host.env" "$OUT")"
    # Control: two SEPARATE files holding the same bytes, declared the same two ways, DO red — so
    # the arm above is about file identity and not about a leg that had stopped firing.
    rm -f "$SEAT/.kanban-hard-token"
    printf '%s\n' "$FAKE" > "$SEAT/.kanban-hard-token"
    run_check
    eq "control: two real files, same bytes → rc 1" "1" "$RC"
else
    ok "skipped: this filesystem refused a hard link"
fi

echo "== control: per-board isolation — two boards, two DIFFERENT tokens, both in use =="
# The topology card#7245 exists to produce. Failing it would tell every correct multi-board
# install to break itself, so it is asserted as green rather than left to chance.
reset_seat
printf '%s\n' "$FAKE"  > "$SEAT/.kanban-a-token"
printf '%s\n' "$OTHER" > "$SEAT/.kanban-b-token"
mk_board a "$SEAT/.kanban-a-token"
mk_board b "$SEAT/.kanban-b-token"
run_check
eq "per-board isolation → rc 0"              "0"     "$RC"
eq "  …no duplicate finding"                 "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …no second-credential finding"         "false" "$(has 'SECOND kanban credential' "$OUT")"
eq "  …and it says both are in use"          "true"  "$(has 'per-board isolation' "$OUT")"

echo "== ⭐ the card's state: the store points at the SAME credential a board env also holds =="
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
mk_store "$SEAT/.config/coord/kanban-token"
mk_board dev "$SEAT/.kanban-dev-token"
run_check
eq "duplicate credential → rc 1"             "1"     "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …names the file to DELETE"             "true"  "$(has "DELETE $SEAT/.kanban-dev-token" "$OUT")"
eq "  …keeps the store-managed file"         "true"  "$(has "keep $SEAT/.config/coord/kanban-token" "$OUT")"
eq "  …names the source that declares it"    "true"  "$(has "$SEAT/.kanban-dev-board.env" "$OUT")"
eq "  …and points at the doc section"        "true"  "$(has 'docs/INSTALL.md §3b' "$OUT")"

echo "== ⛔ NO VALUE LEAKS — the firing run's whole output, searched for the planted token =="
eq "witness: the planted files really hold it" "true" \
   "$(has "$FAKE" "$(cat "$SEAT/.kanban-dev-token" "$SEAT/.config/coord/kanban-token")")"
eq "witness: the run produced a report to search" "true" \
   "$([ "${#OUT}" -gt 100 ] && echo true || echo false)"
eq "control: the search FINDS that string when it is present" "true" "$(has "$FAKE" "$OUT$FAKE")"
eq "  the token VALUE is absent from stdout+stderr"           "false" "$(has "$FAKE" "$OUT")"
eq "control: the search finds the DIGEST when present"        "true" "$(has "$FAKE_DIGEST" "$OUT$FAKE_DIGEST")"
eq "  the digest is absent too (compared, never printed)"     "false" "$(has "$FAKE_DIGEST" "$OUT")"

echo "== …and the verdict survives --quiet, which is how SessionStart runs it =="
run_check --quiet
eq "--quiet still reds on a duplicate"       "1"     "$RC"
eq "  …and still explains why"               "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and still leaks nothing"              "false" "$(has "$FAKE" "$OUT")"

echo "== ⭐ the copy an install FORGETS: declared by NOTHING, seen only through the glob =="
# docs/INSTALL.md §3b: migrating onto the store's pointer means DROPPING step (c)'s
# KBCARD_TOKEN_FILE line — after which the old ~/.kanban-<name>-token is named by NO source at
# all. A population built from declarations alone answers `ok — one kanban token file resolves`
# over exactly that seat, which is the state §3b tells the operator this check reports. The
# population is therefore the declared sources PLUS the literal glob `~/.kanban-*-token`.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"            # the forgotten copy: nothing names it
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
mk_store "$SEAT/.config/coord/kanban-token"
mk_board dev                                                  # step (c) dropped — declares no token
run_check
eq "an UNDECLARED same-digest copy → rc 1"   "1"     "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …names the forgotten file to DELETE"   "true"  "$(has "DELETE $SEAT/.kanban-dev-token" "$OUT")"
eq "  …says NO source THIS CHECK WALKS declares it" "true" \
   "$(has 'NO source this check walks declares it' "$OUT")"
eq "  …states the population it walked"      "true"  "$(has '`~/.kanban-*-token` scan' "$OUT")"
# The GATING arm is the one that tells an operator to DELETE a file, so it carries the same
# bound the ⚠ arm carries: a board env reached only through $KBCARD_BOARD_ENV is outside the
# population this check walks, so "nothing declares it" is a claim about what it CAN see. A
# `$KBCARD_BOARD_ENV`-only board declaring this file plus a store copy lands here, and an
# unconditional `rm` there breaks that board (`kb_resolve_env` rc 5) on the check's own advice.
eq "  …and names what it cannot see"         "true" \
   "$(has 'reached only through $KBCARD_BOARD_ENV' "$OUT")"
eq "  …and the remedy is rm, not a config edit" "true" \
   "$(has 'UNDECLARED copy is named by no config line' "$OUT")"
eq "  …with the rm-is-the-whole-remedy sentence made CONDITIONAL on that bound" "true" \
   "$(has 'unless a board env reached only through $KBCARD_BOARD_ENV declares it' "$OUT")"
eq "  …no DROP-the-declaration sentence, since there is none" "false" \
   "$(has 'Then either DROP the KBCARD_TOKEN_FILE line' "$OUT")"
eq "  …keeping the store-managed file"       "true"  "$(has "keep $SEAT/.config/coord/kanban-token" "$OUT")"
eq "control: the search FINDS the value when present" "true" "$(has "$FAKE" "$OUT$FAKE")"
eq "  …and the token VALUE is absent"        "false" "$(has "$FAKE" "$OUT")"
eq "control: the search finds the DIGEST when present" "true" "$(has "$FAKE_DIGEST" "$OUT$FAKE_DIGEST")"
eq "  …and the digest is absent too"         "false" "$(has "$FAKE_DIGEST" "$OUT")"

echo "-- control: the SAME bytes in a file OUTSIDE the glob are not reported --"
# `~/.kanban-dev-token.bak` does not match `~/.kanban-*-token`. That edge is what the glob being
# STATED verbatim on every surface buys the operator: the check does not sweep $HOME, and a
# reader can tell which file it would have missed without running it.
mv "$SEAT/.kanban-dev-token" "$SEAT/.kanban-dev-token.bak"
run_check
eq "a copy outside the glob → rc 0"          "0"     "$RC"
eq "  …no duplicate reported"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and that file is never named"         "false" "$(has '.kanban-dev-token.bak' "$OUT")"
eq "  …the seat reads as one resolving file" "true"  "$(has 'one kanban token file resolves' "$OUT")"

echo "-- an UNDECLARED file holding a DIFFERENT token is the ⚠ arm, not the ✗ one --"
rm -f "$SEAT/.kanban-dev-token.bak"
printf '%s\n' "$OTHER" > "$SEAT/.kanban-dev-token"
run_check
eq "undeclared, different value → rc 0"      "0"     "$RC"
eq "  …named as a SECOND credential"         "true"  "$(has 'SECOND kanban credential' "$OUT")"
eq "  …distinguished from a stale copy"      "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …with the rm-or-adopt remedy"          "true"  "$(has "rm $SEAT/.kanban-dev-token" "$OUT")"
# The remedy sentence carries the SAME bound the label does: "nothing declares it" is a claim
# about the sources this check WALKS, and a board env reached only through $KBCARD_BOARD_ENV is
# not one of them. Asserted here because a remedy sentence is where an operator reads it.
eq "  …and the remedy keeps the bound on 'declares it'" "true" \
   "$(has 'no source this check walks declares it, so nothing rotates it' "$OUT")"
eq "  …and no declaration to delete is implied" "false" \
   "$(has 'delete it and the declaration naming it' "$OUT")"
eq "  …and it leaks nothing"                 "false" "$(has "$OTHER" "$OUT")"
# ⚠ arms ride stderr, which --quiet does NOT silence — only the `ok` lines are suppressed. Driven
# here because a `warn()` that honoured QUIET would leave every rc-0 finding invisible at
# SessionStart, which is the one place this leg is actually read.
run_check --quiet
eq "  …and the ⚠ still prints under --quiet" "true"  "$(has 'SECOND kanban credential' "$OUT")"
eq "  …at rc 0"                              "0"     "$RC"

echo "== ⭐ the SAME credential under DIFFERENT terminators is ONE credential =="
# IDENTITY IS WHAT THE READERS SEE, NOT THE RAW BYTES. Every consumer takes a token through the
# lib's `kb_token_file_read` — `kb_read_token`, the board-env reads, `next-dl` — which strips
# TRAILING WHITESPACE (card#9777; `$(cat …)`'s trailing newlines before it). So a file written by docs/INSTALL.md §3b step
# (b)'s own recipe (`printf '%s'`, no terminator) and one an editor or a `>>` terminated hold
# the SAME credential as far as every tool on this seat is concerned. A digest over raw bytes
# answers `ok — each a different credential` at rc 0 over exactly the state this leg exists to
# detect — the confident-wrong direction, and one the whole fixture set above cannot see,
# because every one of its files is written `'%s\n'`.

echo "-- (a) the store-pointer + forgotten-copy shape --"
reset_seat
printf '%s'   "$FAKE" > "$SEAT/.kanban-dev-token"              # §3b step (b): NO trailing newline
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"     # the same credential, terminated
mk_store "$SEAT/.config/coord/kanban-token"
mk_board dev                                                    # step (c) dropped: nothing names it
run_check
eq "mismatched terminators, one credential → rc 1" "1"    "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …names the forgotten file to DELETE"   "true"  "$(has "DELETE $SEAT/.kanban-dev-token" "$OUT")"
eq "  …and never calls them different credentials" "false" \
   "$(has 'each a different credential' "$OUT")"
eq "  …and no SECOND-credential finding"     "false" "$(has 'SECOND kanban credential' "$OUT")"
eq "control: the search FINDS the value when present" "true" "$(has "$FAKE" "$OUT$FAKE")"
eq "  …and the token VALUE is absent"        "false" "$(has "$FAKE" "$OUT")"
# Positive control: the SAME pair written byte-identically reds the same way, so the row above
# is about the terminator and not about a fixture that reds for some other reason.
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
run_check
eq "control: the byte-identical pair → rc 1" "1"     "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"

echo "-- (b) two DECLARED boards, one credential, two terminators --"
reset_seat
printf '%s'   "$FAKE" > "$SEAT/.kanban-a-token"
printf '%s\n' "$FAKE" > "$SEAT/.kanban-b-token"
mk_board a "$SEAT/.kanban-a-token"
mk_board b "$SEAT/.kanban-b-token"
run_check
eq "two boards, one credential, two terminators → rc 1" "1" "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and NOT blessed as per-board isolation" "false" "$(has 'per-board isolation' "$OUT")"
eq "  …and leaks nothing"                    "false" "$(has "$FAKE" "$OUT")"
# Positive control, same seat, byte-identical files.
printf '%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
run_check
eq "control: the byte-identical pair → rc 1" "1"     "$RC"

echo "-- (c) control: two GENUINELY different credentials are still two --"
# The negative direction of the same normalisation: stripping trailing newlines must not
# collapse two different tokens into one, which would red every correct multi-board seat.
printf '%s'   "$FAKE"  > "$SEAT/.kanban-a-token"
printf '%s\n' "$OTHER" > "$SEAT/.kanban-b-token"
run_check
eq "different credentials, mismatched terminators → rc 0" "0" "$RC"
eq "  …no duplicate invented"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …reported as per-board isolation"      "true"  "$(has 'per-board isolation' "$OUT")"
# …and the ⚠ arm still separates them when one is undeclared.
reset_seat
printf '%s\n' "$FAKE"  > "$SEAT/.config/coord/kanban-token"
printf '%s'   "$OTHER" > "$SEAT/.kanban-dev-token"
mk_store "$SEAT/.config/coord/kanban-token"
mk_board dev
run_check
eq "an undeclared DIFFERENT credential → rc 0" "0"    "$RC"
eq "  …named as a SECOND credential"         "true"  "$(has 'SECOND kanban credential' "$OUT")"
eq "  …and not as a duplicate"               "false" "$(has 'DUPLICATE kanban token' "$OUT")"

echo "-- (d) TRAILING is the whole normalisation: interior bytes still decide --"
# kb_token_file_read strips trailing whitespace and nothing else. Both halves are driven, because
# a normalisation that went one character further would merge two real credentials silently.
reset_seat
printf '%s\n\n\n' "$FAKE" > "$SEAT/.kanban-a-token"
printf '%s'       "$FAKE" > "$SEAT/.kanban-b-token"
mk_board a "$SEAT/.kanban-a-token"
mk_board b "$SEAT/.kanban-b-token"
run_check
eq "several trailing newlines vs none → rc 1" "1"     "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
printf 'AB%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
printf 'A\nB%s'  "$FAKE" > "$SEAT/.kanban-b-token"
run_check
eq "control: an INTERIOR newline is still a difference → rc 0" "0" "$RC"
eq "  …no duplicate invented"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"

echo "-- (e) a CRLF copy and a trailing-space copy are the SAME credential (card#9777) --"
# The readers strip trailing CR/space/tab too, so these are one credential to every tool — and the
# control below keeps an INTERIOR CR a difference, the half that must not merge two real tokens.
reset_seat
printf '%s\r\n' "$FAKE" > "$SEAT/.kanban-a-token"
printf '%s\n'   "$FAKE" > "$SEAT/.kanban-b-token"
mk_board a "$SEAT/.kanban-a-token"
mk_board b "$SEAT/.kanban-b-token"
run_check
eq "CRLF vs LF, one credential → rc 1"        "1"     "$RC"
eq "  …named as a duplicate"                 "true"  "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and leaks nothing"                    "false" "$(has "$FAKE" "$OUT")"
printf '%s \t\n' "$FAKE" > "$SEAT/.kanban-a-token"
run_check
eq "trailing space/tab vs none, one credential → rc 1" "1" "$RC"
printf 'A\r%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
printf 'A%s\n'   "$FAKE" > "$SEAT/.kanban-b-token"
run_check
eq "control: an INTERIOR CR is still a difference → rc 0" "0" "$RC"
eq "  …no duplicate invented"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"

echo "== two DIFFERENT live credentials → reported, distinguished, and NOT gated =="
# The host env declares one, every board overrides it: nothing on this seat resolves the host's
# file, so it is a second live credential that only its own operator remembers to rotate.
reset_seat
printf '%s\n'  "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$OTHER" > "$SEAT/.kanban-legacy-token"
printf 'export KBCARD_TOKEN_FILE="%s"\n' "$SEAT/.kanban-legacy-token" > "$SEAT/.kanban-host.env"
mk_board dev "$SEAT/.kanban-dev-token"
run_check
eq "different values → rc 0 (reported, not gated)" "0"    "$RC"
eq "  …named as a SECOND credential"         "true"  "$(has 'SECOND kanban credential' "$OUT")"
eq "  …distinguished from a stale copy"      "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …names the orphaned file"              "true"  "$(has "$SEAT/.kanban-legacy-token" "$OUT")"
eq "  …and the source that declares it"      "true"  "$(has "$SEAT/.kanban-host.env" "$OUT")"
eq "  …and leaks neither value"              "false" "$(has "$OTHER" "$OUT")"
# M2: the two original remedies BOTH change a topology INSTALL §3b sanctions, and the first one
# deletes a declaration and a token file belonging to the coord framework's own tooling, which
# this toolkit does not own. The third arm is what makes the ⚠ readable as "possibly nothing".
eq "  …offers the supported shadowed-pointer arm" "true" \
   "$(has 'this is the supported shadowed-pointer install' "$OUT")"
# M3: the predicate is the board-env GLOB, so the claim has to carry that bound — a board env
# reached only through $KBCARD_BOARD_ENV is documented back-compat and is not in the population.
eq "  …bounds the boards it consulted"       "true" \
   "$(has 'any board declared under `~/.kanban-*-board.env` resolves' "$OUT")"
eq "  …and names what it cannot see"         "true" \
   "$(has 'reached only through $KBCARD_BOARD_ENV' "$OUT")"
run_check --quiet
eq "  …the ⚠ survives --quiet"               "true"  "$(has 'SECOND kanban credential' "$OUT")"
eq "  …still at rc 0"                        "0"     "$RC"

echo "== the AMBIENT KBCARD_TOKEN_FILE is a source too =="
# The tier an operator shell creates by sourcing a board env, or a hook by exporting one. It is
# the one source that is not a file on the box, so it is the one a file-walking implementation
# would silently omit — and omitting it is a MISSED duplicate, the failure direction that reads
# as healthy.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
# OUTSIDE the `~/.kanban-*-token` glob, deliberately: inside it the file is a member of the
# undeclared population and the control below would red on the SCAN's finding rather than on the
# ambient tier's, measuring a different claim than it names.
STRAY="$SEAT/.config/coord/ambient.token"
printf '%s\n' "$FAKE" > "$STRAY"
mk_board dev "$SEAT/.kanban-dev-token"
RC=0
OUT="$(HOME="$SEAT" PATH=/usr/bin:/bin env -u COORD_CREDENTIALS -u KANBAN_HOST_ENV \
       KBCARD_TOKEN_FILE="$STRAY" "$CHECK" 2>&1)" || RC=$?
eq "an ambient duplicate is seen → rc 1"     "1"     "$RC"
eq "  …and the environment is named as the source" "true" \
   "$(has 'exported into this process' "$OUT")"
eq "  …naming the stray file to delete"      "true"  "$(has "$STRAY" "$OUT")"
eq "  …and leaking nothing"                  "false" "$(has "$FAKE" "$OUT")"
# Control: the same seat WITHOUT the ambient export is clean, so the assertion above is about
# that tier and not about the two files merely existing.
run_check
eq "control: the same two files with no ambient export → rc 0" "0" "$RC"

echo "== the mirror's REFUSALS are the lib's: an inline store token resolves NOTHING =="
# Same two files as the card's state above — but the store declares an INLINE token and no
# pointer, so the tools resolve nothing from it and neither may this leg. A mirror that read the
# inline form would invent a source and report a duplicate the operator cannot act on.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
printf '[kanban]\napi_token = %s\n' "$FAKE" > "$SEAT/.config/coord/credentials.ini"
mk_board dev "$SEAT/.kanban-dev-token"
run_check
eq "inline store token → rc 0"               "0"     "$RC"
eq "  …no duplicate reported"                "false" "$(has 'DUPLICATE kanban token' "$OUT")"
eq "  …and the inline value is not echoed"   "false" "$(has "$FAKE" "$OUT")"
# Control: the SAME two files, with the store spelling a POINTER, do red — so the assertion
# above is about the inline refusal and not about a leg that had stopped firing.
mk_store "$SEAT/.config/coord/kanban-token"
run_check
eq "control: the same files under a POINTER → rc 1" "1" "$RC"

echo "== no board env ⇒ no resolution context ⇒ silent =="
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
mk_store "$SEAT/.config/coord/kanban-token"
run_check
eq "two files, no board env → rc 0"          "0"     "$RC"
eq "  …and nothing is claimed about them"    "false" "$(has 'kanban token' "$OUT")"

echo "== cannot digest ⇒ honest UNKNOWN, not ok, and not a verdict =="
# sha256sum shadowed by a stub that fails. The seat is the card's duplicate state, so the leg
# has something real to be unable to judge.
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
mk_store "$SEAT/.config/coord/kanban-token"
mk_board dev "$SEAT/.kanban-dev-token"
mkdir -p "$TMP/stub"; printf '#!/bin/sh\nexit 1\n' > "$TMP/stub/sha256sum"; chmod +x "$TMP/stub/sha256sum"
STUB_PATH="$TMP/stub:" run_check
eq "no digest tool → rc 0"                   "0"     "$RC"
eq "  …says CANNOT BE VERIFIED"              "true"  "$(has 'CANNOT BE VERIFIED' "$OUT")"
eq "  …and does not guess a verdict"         "false" "$(has 'DUPLICATE kanban token' "$OUT")"
STUB_PATH="$TMP/stub:" run_check --quiet
eq "  …and the ⚠ survives --quiet"           "true"  "$(has 'CANNOT BE VERIFIED' "$OUT")"
eq "  …and the missing digest tool is the cause it gives" "true|false" \
   "$(has 'no working sha256sum was found' "$OUT")|$(has 'token file could not be read' "$OUT")"
run_check
eq "control: with the real sha256sum the same seat reds" "1" "$RC"

echo "== a token file that cannot be read is named as the cause, not sha256sum =="
reset_seat
printf '%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
mkdir "$SEAT/tokdir"
mk_board a "$SEAT/.kanban-a-token"
mk_board b "$SEAT/tokdir"
# A folder passes -r and -s; gawk skips one with a warning and mawk fails on it.
for awk_bin in gawk mawk; do
    command -v "$awk_bin" >/dev/null 2>&1 || { echo "  skip the folder rows under $awk_bin (not installed)"; continue; }
    mkdir -p "$TMP/stub-$awk_bin"; ln -sf "$(command -v "$awk_bin")" "$TMP/stub-$awk_bin/awk"
    STUB_PATH="$TMP/stub-$awk_bin:" run_check
    eq "$awk_bin: a token path that is a folder → rc 0, UNKNOWN, named, no ok about the tokens" "0|true|true|false" \
       "$RC|$(has "token file could not be read: $SEAT/tokdir (named by $SEAT/.kanban-b-board.env), which is a folder" "$OUT")|$(has 'CANNOT BE VERIFIED' "$OUT")|$(has 'runtime-check: ok' "$OUT")"
    eq "$awk_bin:   …and sha256sum is not blamed" "false" "$(has 'sha256sum' "$OUT")"
done
mk_board a "$SEAT/tokdir"; rm "$SEAT/.kanban-a-token"
run_check --quiet
eq "a folder as the ONLY token path → named, no ok" "0|true|false" "$RC|$(has 'which is a folder' "$OUT")|$(has 'runtime-check: ok' "$OUT")"
printf '%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
mk_board a "$SEAT/.kanban-a-token"
printf '%s\n' "$FAKE" > "$SEAT/.kanban-c-token"
run_check
eq "two files with one credential beside it are still a duplicate" "1|true" "$RC|$(has 'DUPLICATE kanban token' "$OUT")"
rm "$SEAT/.kanban-c-token"; rmdir "$SEAT/tokdir"; printf '%s\n' "$OTHER" > "$SEAT/tokdir"
run_check
eq "control: a real file in its place → judged, and ok" "0|true" "$RC|$(has 'per-board isolation' "$OUT")"
# The read fails after the permission probe passed, as an I/O error does.
mkdir -p "$TMP/stub-awk"
printf '#!/bin/sh\n[ ! /dev/fd/0 -ef "%s" ] || exit 2\nexec %s "$@"\n' "$SEAT/tokdir" "$(command -v awk)" > "$TMP/stub-awk/awk"
chmod +x "$TMP/stub-awk/awk"
STUB_PATH="$TMP/stub-awk:" run_check
eq "a file whose read fails → rc 0, UNKNOWN, the file named, sha256sum not blamed" "0|true|true|false" \
   "$RC|$(has "token file could not be read: $SEAT/tokdir (named by $SEAT/.kanban-b-board.env)" "$OUT")|$(has 'CANNOT BE VERIFIED' "$OUT")|$(has 'sha256sum' "$OUT")"
if [ "$(id -u)" -ne 0 ]; then
    chmod 000 "$SEAT/tokdir"; run_check; chmod 600 "$SEAT/tokdir"
    eq "a declared token file without read permission → named, no ok" "0|true|false" \
       "$RC|$(has "token file could not be read: $SEAT/tokdir" "$OUT")|$(has 'runtime-check: ok' "$OUT")"
else
    echo "  skip the unreadable token file row (running as root)"
fi

echo "== a host env or a store that cannot be read: what it declares is not called undeclared =="
if [ "$(id -u)" -ne 0 ]; then
    for src in .kanban-host.env .config/coord/credentials.ini; do
        reset_seat
        printf '%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
        printf '%s\n' "$OTHER" > "$SEAT/.kanban-shared-token"
        mk_board a "$SEAT/.kanban-a-token"
        mk_board b
        if [ "$src" = .kanban-host.env ]; then printf 'export KBCARD_TOKEN_FILE="%s"\n' "$SEAT/.kanban-shared-token" > "$SEAT/$src"
        else mk_store "$SEAT/.kanban-shared-token"; fi
        run_check
        eq "control: $src readable → ok" "0|true" "$RC|$(has 'per-board isolation' "$OUT")"
        chmod 000 "$SEAT/$src"; run_check --quiet
        eq "$src unreadable → rc 0, named, its token file not called a second credential" "0|true|false" \
           "$RC|$(has "$SEAT/$src exists but is not readable" "$OUT")|$(has 'SECOND kanban credential' "$OUT")"
        run_check
        eq "  …and no ok" "false" "$(has 'runtime-check: ok' "$OUT")"
        printf '%s\n' "$FAKE" > "$SEAT/.kanban-shared-token"; run_check
        eq "  …and a duplicate is still a duplicate" "1|true" "$RC|$(has 'DUPLICATE kanban token' "$OUT")"
        chmod 600 "$SEAT/$src"
    done
else
    echo "  skip the unreadable host env and store rows (running as root)"
fi

echo "== an env that is a folder, and a file whose folder may not be searched, are named, not absent =="
for src in .kanban-host.env .kanban-b-board.env; do
    reset_seat
    printf '%s\n' "$FAKE"  > "$SEAT/.kanban-a-token"
    printf '%s\n' "$OTHER" > "$SEAT/.kanban-shared-token"
    mk_board a "$SEAT/.kanban-a-token"
    mkdir "$SEAT/$src"
    run_check
    eq "$src is a folder → rc 0, named, no ok, no second credential" "0|true|false|false" \
       "$RC|$(has "$SEAT/$src is a folder, not a file" "$OUT")|$(has 'runtime-check: ok' "$OUT")|$(has 'SECOND kanban credential' "$OUT")"
    rmdir "$SEAT/$src"
done
if [ "$(id -u)" -ne 0 ]; then
    reset_seat
    printf '%s\n' "$FAKE" > "$SEAT/.kanban-a-token"
    mkdir "$SEAT/locked"; printf '%s\n' "$OTHER" > "$SEAT/locked/tok"
    mk_board a "$SEAT/.kanban-a-token"
    mk_board b "$SEAT/locked/tok"
    chmod 600 "$SEAT/locked"; run_check; chmod 700 "$SEAT/locked"
    eq "a declared token file in a folder without search permission → rc 0, named with the cause, no ok" "0|true|false" \
       "$RC|$(has "token file could not be read: $SEAT/locked/tok (named by $SEAT/.kanban-b-board.env), because its folder may not be searched" "$OUT")|$(has 'runtime-check: ok' "$OUT")"
    run_check
    eq "control: searchable again → judged, and ok" "0|true" "$RC|$(has 'per-board isolation' "$OUT")"
    mk_board b "$SEAT/locked/absent"; run_check
    eq "control: a token file that is only missing is not reported" "false" "$(has 'could not be read' "$OUT")"
else
    echo "  skip the unsearchable folder rows (running as root)"
fi

echo "== a board env that exists but cannot be read is UNKNOWN, not skipped =="
if [ "$(id -u)" -ne 0 ]; then
    reset_seat
    printf '%s\n' "$FAKE"  > "$SEAT/.kanban-a-token"
    mk_board a "$SEAT/.kanban-a-token"
    mk_board b "$SEAT/.kanban-b-token"
    chmod 000 "$SEAT/.kanban-b-board.env"
    run_check
    eq "unreadable board env → rc 0, named, no ok about the tokens" "0|true|false" \
       "$RC|$(has "the board env $SEAT/.kanban-b-board.env exists but is not readable" "$OUT")|$(has 'runtime-check: ok — one kanban token' "$OUT")"
    # The unreadable env is the one that declares this file, so "no board resolves it" would be false.
    printf '%s\n' "$OTHER" > "$SEAT/.kanban-b-token"
    run_check --quiet
    eq "its token file is not called a second credential, and the ⚠ survives --quiet" "0|true|false" \
       "$RC|$(has 'is not readable' "$OUT")|$(has 'SECOND kanban credential' "$OUT")"
    printf '%s\n' "$FAKE" > "$SEAT/.kanban-b-token"
    run_check
    eq "two files with one credential are still a duplicate" "1|true" "$RC|$(has 'DUPLICATE kanban token' "$OUT")"
    printf '%s\n' "$OTHER" > "$SEAT/.kanban-b-token"
    chmod 600 "$SEAT/.kanban-b-board.env"
    run_check
    eq "control: readable again → judged, and ok" "0|true|false" \
       "$RC|$(has 'per-board isolation' "$OUT")|$(has 'is not readable' "$OUT")"
else
    ok "skipped: running as root, where a 000 mode is not a refusal"
fi

echo "== a store that exists but cannot be read is UNKNOWN, not absent =="
if [ "$(id -u)" -ne 0 ]; then
    reset_seat
    printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
    mk_board dev "$SEAT/.kanban-dev-token"
    mk_store "$SEAT/.config/coord/kanban-token"
    chmod 000 "$SEAT/.config/coord/credentials.ini"
    run_check
    eq "unreadable store → rc 0"             "0"    "$RC"
    eq "  …and says so, as UNKNOWN"          "true" "$(has 'is not readable' "$OUT")"
    run_check --quiet
    eq "  …and that ⚠ survives --quiet"      "true" "$(has 'is not readable' "$OUT")"
    chmod 600 "$SEAT/.config/coord/credentials.ini"
    run_check
    eq "control: readable again → silent about readability" "false" "$(has 'is not readable' "$OUT")"
else
    ok "skipped: running as root, where a 000 mode is not a refusal"
fi

echo "== a credential-SHAPED value in a _file slot is refused and never rendered =="
# Both halves of that refusal, because they are two different pieces of code. In the STORE the
# mirror refuses exactly as the lib does and says nothing — the lib is loud about it at every
# tool's use site, and a second voice at SessionStart is noise. In a BOARD ENV nothing else
# looks, so this leg refuses it itself and says the source is UNJUDGED rather than passing a
# token-shaped value into a message as if it were a path.
reset_seat
PASTED='ghp_NOTAREALTOKEN000000000000000000000000'
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
mk_board dev "$SEAT/.kanban-dev-token"
mk_store "$PASTED"
run_check
eq "pasted secret in the store → rc 0"       "0"     "$RC"
eq "  …its text is NOT rendered"             "false" "$(has "$PASTED" "$OUT")"
eq "  …and no source is invented from it"    "false" "$(has 'DUPLICATE kanban token' "$OUT")"

reset_seat
mk_board dev "$PASTED"
run_check
eq "pasted secret in a board env → rc 0"     "0"     "$RC"
eq "  …its text is NOT rendered"             "false" "$(has "$PASTED" "$OUT")"
eq "  …and that source is named UNJUDGED"    "true"  "$(has 'UNJUDGED' "$OUT")"
eq "  …naming the file that declares it"     "true"  "$(has "$SEAT/.kanban-dev-board.env" "$OUT")"
run_check --quiet
eq "  …and that ⚠ survives --quiet"          "true"  "$(has 'UNJUDGED' "$OUT")"

echo "== the population LITERAL is stated verbatim wherever this leg is described =="
# `~/.kanban-*-token` is restated on SIX surfaces — this bin's header and three of its
# messages, docs/INSTALL.md §3b, README.md's tool row — and NONE of them is the population:
# the scan loop is. A check's edge is not guessable from its output, which is the whole reason
# those surfaces spell the glob out, so a restatement that drifts from the loop is worse than
# silence — it tells an operator a `~/.kanban-dev-token.bak` is covered when it is not.
# Extracted from the loop the same way the mirror block below extracts its functions, and
# EXITS 1 if the extraction fails, so a reshaped loop reds the build instead of retiring the
# comparison.
_pop_glob() { # <bin> -> the glob the token scan walks, as written in its `for` line
    sed -n 's|^[[:space:]]*for [A-Za-z_][A-Za-z0-9_]* in "\$HOME"/\(\.kanban-[^;"]*-token\); do$|~/\1|p' "$1"
}
POP_LIT="$(_pop_glob "$CHECK")"
[ -n "$POP_LIT" ] || { echo "selftest: could not extract the token-scan glob from $CHECK — did the loop change shape?" >&2; exit 1; }
INSTALL_3B="$(sed -n '/^## 3b\./,/^## 4\./p' "$HERE/../docs/INSTALL.md")"
README_ROW="$(sed -n '/| `bin\/agent-board-toolkit-runtime-check` |/p' "$HERE/../README.md")"
BIN_HEADER="$(sed -n '/^#!/,/^set -euo pipefail$/p' "$CHECK")"
eq "control: the INSTALL §3b section was extracted"  "true" "$([ "${#INSTALL_3B}" -gt 500 ] && echo true || echo false)"
eq "control: the README tool row was extracted"    "true" "$([ "${#README_ROW}" -gt 200 ] && echo true || echo false)"
eq "control: the bin header was extracted"         "true" "$([ "${#BIN_HEADER}" -gt 500 ] && echo true || echo false)"
eq "the bin header states the glob the scan walks" "true" "$(has "$POP_LIT" "$BIN_HEADER")"
eq "docs/INSTALL.md §3b states it verbatim"          "true" "$(has "$POP_LIT" "$INSTALL_3B")"
eq "README.md's tool row states it verbatim"       "true" "$(has "$POP_LIT" "$README_ROW")"
# Positive control: the same extraction over a bin whose glob is MUTATED yields the mutated
# literal, and none of the three surfaces carries it — so the three rows above are the surfaces
# agreeing with the loop, not a search that matches whatever it is given.
sed 's|\.kanban-\*-token|.kanban-MUTATED-token|g' "$CHECK" > "$TMP/mutant-bin"
MUT_LIT="$(_pop_glob "$TMP/mutant-bin")"
# Asserted as a VALUE, not as "different from POP_LIT": an extraction that broke and answered ""
# would satisfy the inequality and every absence row below, measuring nothing at all.
eq "control: the mutation moved the extracted literal" "~/.kanban-MUTATED-token" "$MUT_LIT"
eq "control: the mutated glob is in NO surface (bin)"    "false" "$(has "$MUT_LIT" "$BIN_HEADER")"
eq "control: the mutated glob is in NO surface (INSTALL)" "false" "$(has "$MUT_LIT" "$INSTALL_3B")"
eq "control: the mutated glob is in NO surface (README)" "false" "$(has "$MUT_LIT" "$README_ROW")"

# ── mirror parity: the three functions runtime-check duplicates from the lib ──────────────────
echo "== mirror parity vs bin/_kb-board-lib.sh =="
for fn in _rc_expand_home _rc_looks_like_pasted_secret _rc_unread _rc_store_pointer _rc_declared_token_file; do
    _adopt_fn "$CHECK" "$fn"
done
# shellcheck source=/dev/null
source "$LIB"
KB_PROG="token-duplication-selftest"
export HOME="$SEAT"
reset_seat

# The table's SIZE is counted as the rows run and printed below, never typed: a number written
# into a doc or a PR body is a quoted authority that survives the edit that falsifies it — the
# `16 store shapes` this file was once described by was 15 on the day it was written.
n_home=0; n_secret=0; n_store=0; n_boardenv=0

echo "-- _rc_expand_home vs _kb_expand_home --"
for v in '~' '~/tok' '$HOME' '$HOME/tok' '${HOME}' '${HOME}/tok' '/abs/tok' '~user/tok' 'rel/tok' ''; do
    n_home=$((n_home + 1))
    eq "expand_home agrees on [$v]" "$(_kb_expand_home "$v")" "$(_rc_expand_home "$v")"
done

echo "-- _rc_looks_like_pasted_secret vs _kb_looks_like_pasted_secret --"
for v in 'ghp_NOTAREALTOKEN000000000000000000000000' 'GHP_UPPERCASE0000000000000000000000' \
         'glpat-000000000000000000000' 'xoxb-0000000000000000000000000' '~/tok' '/x/tok' \
         'tok.txt' 'REPLACE_ME' 'C:\creds\tok' 'aaaaaaaaaaaaaaaaaaaaaaaaaaaa' 'short' ''; do
    n_secret=$((n_secret + 1))
    l=refuse; _kb_looks_like_pasted_secret "$v" && l=accept
    r=refuse; _rc_looks_like_pasted_secret "$v" && r=accept
    eq "pasted-secret shape agrees on [$v]" "$l" "$r"
done

echo "-- _rc_store_pointer vs kb_coord_store_token_file --"
printf 'store-token\n' > "$TMP/store.token"
STORE="$SEAT/.config/coord/credentials.ini"
export COORD_CREDENTIALS="$STORE"
store_case() { # <label> <ini body...>
    local label="$1"; shift
    n_store=$((n_store + 1))
    if [ "$#" -eq 0 ]; then rm -f "$STORE"; else printf '%s\n' "$@" > "$STORE"; fi
    local lo="" lrc=0 ro="" rrc=0
    lo="$(kb_coord_store_token_file 2>/dev/null)" || lrc=$?
    ro="$(_rc_store_pointer 2>/dev/null)" || rrc=$?
    eq "store rung agrees on $label (rc)"     "$lrc" "$rrc"
    eq "store rung agrees on $label (stdout)" "$lo"  "$ro"
    LAST_LIB_OUT="$lo"; LAST_LIB_RC="$lrc"
}
store_case "no store file at all"
store_case "a pointer"                 '[kanban]' "api_token_file = $TMP/store.token"
eq "  control: that pointer really resolves" "$TMP/store.token" "$LAST_LIB_OUT"
store_case "a ~ pointer"               '[kanban]' 'api_token_file = ~/tok'
store_case 'a $HOME pointer'           '[kanban]' 'api_token_file = $HOME/tok'
store_case "a colon delimiter"         '[kanban]' "api_token_file: $TMP/store.token"
store_case "a case-folded key"         '[kanban]' "API_TOKEN_FILE = $TMP/store.token"
store_case "a duplicated key"          '[kanban]' "api_token_file = $TMP/store.token" "api_token_file = $TMP/other.token"
store_case "an inline token"           '[kanban]' 'api_token = ghp_NOTAREALTOKEN0000000000000000'
store_case "inline AND a pointer"      '[kanban]' 'api_token = ghp_NOTAREALTOKEN0000000000000000' "api_token_file = $TMP/store.token"
store_case "a %%-bearing pointer"      '[kanban]' 'api_token_file = /tmp/%%weird/tok'
store_case "a pasted secret"           '[kanban]' 'api_token_file = ghp_NOTAREALTOKEN000000000000000000000000'
store_case "another section only"      '[github]' "api_token_file = $TMP/store.token"
store_case "a commented-out pointer"   '[kanban]' "# api_token_file = $TMP/store.token"
store_case "an empty store"            ''
store_case "no [kanban] section"       "api_token_file = $TMP/store.token"
if [ "$(id -u)" -ne 0 ]; then
    chmod 000 "$STORE"
    n_store=$((n_store + 1)); lrc=0; rrc=0
    kb_coord_store_token_file >/dev/null 2>&1 || lrc=$?
    _rc_store_pointer >/dev/null 2>&1 || rrc=$?
    eq "store rung agrees on an unreadable store (rc)" "2|2" "$lrc|$rrc"
    chmod 600 "$STORE"; chmod 000 "${STORE%/*}"
    n_store=$((n_store + 1)); lrc=0; rrc=0
    kb_coord_store_token_file >/dev/null 2>&1 || lrc=$?
    _rc_store_pointer >/dev/null 2>&1 || rrc=$?
    chmod 700 "${STORE%/*}"
    eq "store rung agrees on a store in a folder that may not be searched (rc)" "2|2" "$lrc|$rrc"
else
    echo "  skip unreadable-store parity rows (running as root)"
fi
n_store=$((n_store + 1)); lrc=0; rrc=0
COORD_CREDENTIALS="$TMP" kb_coord_store_token_file >/dev/null 2>&1 || lrc=$?
COORD_CREDENTIALS="$TMP" _rc_store_pointer >/dev/null 2>&1 || rrc=$?
eq "store rung agrees on a store path that is a folder (rc)" "2|2" "$lrc|$rrc"

echo "-- _rc_declared_token_file vs kb_board_env_get --"
printf 'export KB_BOARD_ID=7\nexport KBCARD_TOKEN_FILE="%s"\n' "$TMP/store.token" > "$SEAT/.kanban-p-board.env"
printf 'export KB_BOARD_ID=8\n' > "$SEAT/.kanban-q-board.env"
export KBCARD_TOKEN_FILE="$TMP/ambient.token"   # the inherited value both must refuse to report
for envf in "$SEAT/.kanban-p-board.env" "$SEAT/.kanban-q-board.env" "$SEAT/.kanban-absent-board.env"; do
    n_boardenv=$((n_boardenv + 1))
    lib_v="$(kb_board_env_get "$envf" KBCARD_TOKEN_FILE)"; lib_v="${lib_v%%$'\n'*}"
    mir_v="$(_rc_declared_token_file "$envf" || true)"
    eq "declared-token read agrees on $(basename "$envf")" "$lib_v" "$mir_v"
done
eq "control: the declaring env really declares one" "$TMP/store.token" \
   "$(_rc_declared_token_file "$SEAT/.kanban-p-board.env" || true)"

echo "-- the mirror composes HOST then BOARD, as kb_resolve_env does --"
# A board env may spell its token path against a variable the HOST env sets. `kb_resolve_env`
# sources the host env and THEN the board env into ONE shell, so `$KB_TOKENS/x.token` resolves
# there to a real path; a mirror that sources the board env alone expands it against an EMPTY
# variable and answers a different file — silently, because the bogus path is unreadable, so the
# source is dropped and a seat carrying two copies of one credential reports `ok`.
# Pinned against the RESOLVER, not `kb_board_env_get`: the single-file read cannot express this
# shape at all, which is exactly why the parity block above could not see the divergence.
reset_seat
n_boardenv=$((n_boardenv + 1))
mkdir -p "$SEAT/toks"; printf 'host-composed\n' > "$SEAT/toks/x.token"
printf 'export KB_TOKENS="%s/toks"\nexport KBCARD_API="https://%s/api"\nexport KANBAN_EXPECTED_HOST="%s"\n' \
    "$SEAT" "$HOSTNAME_FIXTURE" "$HOSTNAME_FIXTURE" > "$SEAT/.kanban-host.env"
printf 'export KB_BOARD_ID=9\nexport KBCARD_TOKEN_FILE="$KB_TOKENS/x.token"\n' > "$SEAT/.kanban-h-board.env"
lib_v="$( unset KBCARD_TOKEN_FILE KBCARD_API KANBAN_EXPECTED_HOST KANBAN_HOST_ENV
          kb_resolve_env "$SEAT/.kanban-h-board.env" >/dev/null 2>&1 && printf '%s' "$KB_TOKEN_FILE" )"
mir_v="$(_rc_declared_token_file "$SEAT/.kanban-h-board.env" "$SEAT/.kanban-host.env" || true)"
eq "control: the resolver really composes it" "$SEAT/toks/x.token" "$lib_v"
eq "host-composed token path agrees with the resolver" "$lib_v" "$mir_v"

echo "-- call-site parity: a DECLARED \`~/…\` is literal to the tools, so it must be literal here --"
# THE MIRROR IS GUARDED AT FUNCTION LEVEL, AND THAT CANNOT SEE WHICH SITES CALL A MIRRORED
# FUNCTION. `_kb_expand_home` has ONE call site in the lib — inside `kb_coord_store_token_file`,
# on a value out of the credential STORE — while `kb_declared_token_file` returns a DECLARED
# candidate verbatim. runtime-check had THREE, so a board env spelling `KBCARD_TOKEN_FILE="~/tok"`
# resolved to a real file here and to a literal `~` directory for every tool (`kb_resolve_env`
# rc 5). The check then credited that board with declaring the copy and could elect a path the
# tools cannot read as the survivor of a duplicate group. Driven through the RESOLVER, not
# through the mirrored function, because the divergence is in the call graph and not in the
# function.
reset_seat
n_boardenv=$((n_boardenv + 1))
printf 'export KBCARD_API="https://%s/api"\nexport KANBAN_EXPECTED_HOST="%s"\n' \
    "$HOSTNAME_FIXTURE" "$HOSTNAME_FIXTURE" > "$SEAT/.kanban-host.env"
printf 'export KB_BOARD_ID=11\nexport KBCARD_TOKEN_FILE="~/.kanban-dev-token"\n' > "$SEAT/.kanban-dev-board.env"
printf '%s\n' "$FAKE" > "$SEAT/.kanban-dev-token"
printf '%s\n' "$FAKE" > "$SEAT/.config/coord/kanban-token"
mk_store "$SEAT/.config/coord/kanban-token"
tilde_rc=0
( unset KBCARD_TOKEN_FILE KBCARD_API KANBAN_EXPECTED_HOST KANBAN_HOST_ENV
  kb_resolve_env "$SEAT/.kanban-dev-board.env" ) >/dev/null 2>&1 || tilde_rc=$?
eq "control: the tools really refuse the literal \`~\` (rc 5)" "5" "$tilde_rc"
run_check
eq "  …so the check does NOT credit that board env with declaring it" "false" \
   "$(has "$SEAT/.kanban-dev-board.env" "$OUT")"
eq "  …and reports the copy as one no source it walks declares" "true" \
   "$(has 'NO source this check walks declares it' "$OUT")"

echo "-- call-site parity: WHERE the check expands \`~\`, which is the thing that actually drifted --"
# THE ROW ABOVE IS A BEHAVIOURAL WITNESS, AND IT PINS ONE SITE OF THE TWO. Measured, before this
# block existed: restoring `_rc_add_source`'s expansion reds those two rows (2 FAIL), while
# restoring the precedence `eff` expansion — the other half of the same call-graph fix, on the
# arm that says DELETE — left this whole file at rc 0 / 0 FAIL, twice. A scenario row per call
# site is the wrong shape anyway: the divergence is in the CALL GRAPH, so the call graph is what
# is asserted here, and two legs cover both sites and every future one, at either end.
#
# ⛔ THE POPULATION IS THE MIRRORED REGION, NOT THE WHOLE LIB, AND THAT IS card#8548's CORRECTION.
# This leg used to compare `_rc_expand_home` calls in the CHECK against `_kb_expand_home` calls
# ANYWHERE IN THE LIB. The lib is a much larger surface than the four functions runtime-check
# mirrors, so a legitimate new expansion in an UNMIRRORED lib function reds it with no mirror
# drift at all (measured: one planted in `kb_resolve_env`) — and because it reported an
# expected-vs-got COUNT, the obvious remedy it invited was to add a matching call to the mirror,
# which is the opposite of correct. The negative control below is that exact case, and it must
# stay GREEN. A guard that reds on the wrong thing is not a stricter guard, it is a broken one.
#
# WHAT IS ACTUALLY TRUE, in two legs rather than one count:
#   A. Every `_rc_expand_home` call in the check is INSIDE the store-pointer mirror. The check has
#      no business expanding `~` anywhere else — `kb_declared_token_file` returns a declared
#      candidate VERBATIM, so a board env spelling `KBCARD_TOKEN_FILE="~/tok"` is a literal `~`
#      directory to every tool (`kb_resolve_env` rc 5). Both dropped sites (`_rc_add_source`, the
#      precedence `eff`) were outside it; so is every future one, whatever it is called.
#   B. Inside that mirror, it expands as many times as the lib function it mirrors does. This is
#      the only leg that reads the lib, and it reads ONE function of it.
#
# WHAT A CALL SITE IS, STATED, because the answer is a number and a number hides its predicate:
# an occurrence of the name outside a COMMENT line and outside its own `name() {` definition
# line. Comments are excluded because BOTH files narrate this function in prose — a header
# sentence naming it is not a call, and counting it would let a dropped call be paid for by an
# added paragraph. ⚑ Leg B compares HOW MANY, never WHICH: two call graphs of equal size that
# expand in different places inside the mirror satisfy it. That case is what the behavioural row
# above is for.
RC_MIRROR_FN=_rc_store_pointer                 # the check's mirror of…
LIB_STORE_FN=kb_coord_store_token_file         # …this lib function, the lib's only expansion site

# _expand_hits <fn> <file> — "<line>\t<calls on that line>", one record per line that CALLS <fn>.
# ONE predicate: the totals, the per-site line list and every control below read it, so a
# spelling one of them learned and another did not cannot exist.
_expand_hits() {
    awk -v fn="$1" '
        $0 ~ /^[[:space:]]*#/            { next }   # prose naming a function is not a call
        $0 ~ "^" fn "\\(\\)"             { next }   # the definition itself is not a call
        {
            line = $0; n = 0
            while (match(line, "(^|[^A-Za-z0-9_])" fn "([^A-Za-z0-9_]|$)")) {
                n++
                # -1 keeps the delimiter this match consumed, so two calls sharing one space
                # between them are both seen.
                line = substr(line, RSTART + RLENGTH - 1)
            }
            if (n > 0) printf "%s\t%s\n", NR, n
        }
    ' "$2"
}
_call_sites() { _expand_hits "$1" "$2" | awk -F'\t' '{ t += $2 } END { print t + 0 }'; }

# The mirror's SPAN in the check, derived from the text `_fn_src` already extracts rather than by
# a second spelling of the same range — a third hand-spelling of "where does this function start
# and stop" is the very class card#8548 is about. `_fn_src` exits 1 on a rename; the start-line
# lookup is asserted below so a body whose first line stopped being unique cannot answer 0.
_rc_body="$(_fn_src "$CHECK" "$RC_MIRROR_FN")"
_rc_first="${_rc_body%%$'\n'*}"
RC_BODY_START="$(awk -v first="$_rc_first" '$0 == first { print NR; exit }' "$CHECK")"
RC_BODY_END=$((RC_BODY_START + $(printf '%s\n' "$_rc_body" | wc -l) - 1))
_fn_src "$LIB" "$LIB_STORE_FN" > "$TMP/lib-store-rung"

RC_TOTAL="$(_call_sites _rc_expand_home "$CHECK")"
RC_INSIDE="$(_expand_hits _rc_expand_home "$CHECK" \
    | awk -F'\t' -v a="$RC_BODY_START" -v b="$RC_BODY_END" '$1 >= a && $1 <= b { t += $2 } END { print t + 0 }')"
LIB_INSIDE="$(_call_sites _kb_expand_home "$TMP/lib-store-rung")"

# Positive controls FIRST: the two legs below are assertions of ABSENCE, and derivations that
# all broke and answered 0 satisfy both while measuring nothing at all.
eq "control: the mirror's span in the check was located" "true" \
   "$([ -n "$RC_BODY_START" ] && [ "$RC_BODY_START" -gt 0 ] && echo true || echo false)"
eq "control: both call-site derivations found real data" "true" \
   "$([ "$RC_TOTAL" -gt 0 ] && [ "$LIB_INSIDE" -gt 0 ] && echo true || echo false)"

# LEG A — every expansion in the check is inside the mirror. The FAIL NAMES THE DRIFT AND THE
# REMEDY, not a count: the count is what sent the last reader to "add a matching call".
_outside="$(_expand_hits _rc_expand_home "$CHECK" \
    | awk -F'\t' -v a="$RC_BODY_START" -v b="$RC_BODY_END" '$1 < a || $1 > b { print $1 }')"
drift_a=""
if [ -n "$_outside" ]; then
    drift_a="runtime-check expands \`~\` OUTSIDE $RC_MIRROR_FN, at $CHECK line(s): $(printf '%s' "$_outside" | tr '\n' ' ')— DROP the call(s). A DECLARED \`~/…\` is literal to every tool (kb_resolve_env rc 5), so expanding one here credits a board with declaring a file no tool can read, and can elect it as a duplicate group's survivor. Never add a matching call to the lib."
fi
eq "every _rc_expand_home call is inside $RC_MIRROR_FN" "" "$drift_a"

# LEG B — inside the mirror, it expands as often as the lib function it mirrors does.
drift_b=""
if [ "$RC_INSIDE" -lt "$LIB_INSIDE" ]; then
    drift_b="$RC_MIRROR_FN is MISSING an expansion its original performs: $LIB_STORE_FN calls _kb_expand_home $LIB_INSIDE time(s), the mirror calls _rc_expand_home $RC_INSIDE — the mirror resolves a store pointer the tools would have expanded, so it reports a duplicate that is not there or misses the one that is. ADD it to $RC_MIRROR_FN."
elif [ "$RC_INSIDE" -gt "$LIB_INSIDE" ]; then
    drift_b="$RC_MIRROR_FN expands MORE often than $LIB_STORE_FN does ($RC_INSIDE vs $LIB_INSIDE) — DROP the extra call in the mirror. The lib is the authority here; do not add one to $LIB_STORE_FN to match."
fi
eq "$RC_MIRROR_FN expands exactly as often as $LIB_STORE_FN" "" "$drift_b"

# CONTROL, POSITIVE: the counter SEES a planted call, so both legs can red in the drift direction
# — asserted as a VALUE, since "different from RC_TOTAL" is satisfied by a derivation that broke.
awk '{ print } /^[[:space:]]*_rc_expand_home "/ { print }' "$CHECK" > "$TMP/expand-drift-bin"
eq "control: a planted extra call site is counted" "$((RC_TOTAL + 1))" \
   "$(_call_sites _rc_expand_home "$TMP/expand-drift-bin")"

# ⛔ CONTROL, NEGATIVE — THE ONE card#8548 EXISTS FOR, and the reason leg B reads one lib function
# instead of the file. A new `_kb_expand_home` call in an UNMIRRORED lib function is not mirror
# drift and must not red: `kb_resolve_env` is not mirrored into runtime-check at all, so nothing
# about the check is wrong when it grows one. Planted with the lib's own call-line text so this
# measures the predicate and not a typo, and asserted as the UNCHANGED value.
awk '{ print }
     /^kb_resolve_env\(\) \{/ { print "    _kb_expand_home \"$KB_TOKEN_FILE\"" }' "$LIB" > "$TMP/lib-unmirrored-plant"
eq "control: the plant landed (the whole-lib count really moves)" "$(( $(_call_sites _kb_expand_home "$LIB") + 1 ))" \
   "$(_call_sites _kb_expand_home "$TMP/lib-unmirrored-plant")"
_fn_src "$TMP/lib-unmirrored-plant" "$LIB_STORE_FN" > "$TMP/lib-store-rung-planted"
eq "an unrelated _kb_expand_home call elsewhere in the lib is NOT mirror drift" \
   "$LIB_INSIDE" "$(_call_sites _kb_expand_home "$TMP/lib-store-rung-planted")"

echo "== _rc_digest's identity IS kb_token_file_read's (card#9777) =="
# The digest runs in awk because token bytes must not enter a variable there; the lib reads them
# into one because it has to send them. Two spellings of one normalisation, so they are driven over
# one corpus: the digest of each file must equal the sha256 of what the lib's reader hands a tool.
n_ident=0
for _c in 'tok' $'tok\n' $'tok\r\n' $'tok \t\r\n\n' $'tok\n\n\n' $' tok\n' $'to\rk\n' $'a\nb\r\n' $'tok\v\f\n' ''; do
    printf '%s' "$_c" > "$TMP/ident.token"
    _v=""; kb_token_file_read _v "$TMP/ident.token"
    _want="$(printf '%s' "$_v" | sha256sum)"; _want="${_want%% *}"
    eq "digest == sha256(kb_token_file_read) for $(printf '%q' "$_c")" "$_want" "$(_rc_digest "$TMP/ident.token")"
    n_ident=$((n_ident + 1))
done
# Control: the comparison discriminates — a raw-bytes digest of a CRLF file is NOT the reader's.
printf 'tok\r\n' > "$TMP/ident.token"; _v=""; kb_token_file_read _v "$TMP/ident.token"
_want="$(printf '%s' "$_v" | sha256sum)"; _raw="$(sha256sum < "$TMP/ident.token")"
eq "control: the raw-bytes digest of a CRLF file differs from the reader's" "false" \
   "$([[ "${_raw%% *}" == "${_want%% *}" ]] && echo true || echo false)"
unset _c _v _want _raw

echo "== the parity table this run actually drove =="
echo "   $n_store store shapes · $n_home home expansions · $n_secret credential shapes · $n_boardenv board-env reads · $n_ident token-identity rows"
# Positive control: every counter above is incremented INSIDE the loop it describes, so a table
# that stopped running would report zeros rather than a stale total.
eq "every parity table carries rows (positive control)" "true" \
   "$([ "$n_store" -gt 0 ] && [ "$n_home" -gt 0 ] && [ "$n_secret" -gt 0 ] && [ "$n_boardenv" -gt 0 ] \
      && [ "$n_ident" -gt 0 ] \
      && echo true || echo false)"

_summary "token-duplication-selftest"
