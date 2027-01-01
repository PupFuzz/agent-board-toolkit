#!/usr/bin/env bash
# reader-ref-canon-selftest.sh — the one-decorated-integer rule as the LIB-SOURCING bins apply
# it: the shared `KB_JQ_REF_CANON` constant, held level with the vendored standalone's copy of
# the same jq text, and driven end-to-end through the two tools that act on its answer.
#
# THE FAULT IT GUARDS AGAINST. A reader that takes the FIRST DIGIT RUN of a stored
# `payload.dl_number` reads the stamp `2026-08-23` as DL-2026. `bin/board-card-start` would then
# MOVE the wrong card on an ordinary branch checkout, and stay silent about a stamp that no
# correlating tool can read; `bin/next-dl` would raise the DL floor to 2026, which burns every
# number under it for good, because the floor is shared state.
#
# ⛔ WHAT IT GUARDS THAT `promote-ref-canon-selftest.sh` CANNOT. That file owns the standalone
# `bin/promote-released-cards` (which must not source the lib) and the bash MINT predicate in
# `bin/kbcard`. This file owns the THIRD shipped spelling — `KB_JQ_REF_CANON` in
# `bin/_kb-board-lib.sh` — and the bins that prepend it. That file drives the
# standalone's jq text over the shared table in `tests/_ref-canon-cases.sh`; this one asserts the
# lib constant is BYTE-IDENTICAL to that text, so the table's answers hold for the constant too.
# If the standalone's copy ever goes, the constant needs the table run here.
#
# LAYERS, and why each is not redundant:
#   1. byte-identity of the constant, taken from the SHIPPED lib by sourcing it, with the
#      standalone's inline `def norm:`, extracted from the shipped bin;
#   2. a DERIVED census of every stored-stamp read in every lib-sourcing bin, so the N+1th
#      reader cannot join the tree unguarded and undeclared;
#   3. the two bins as PROCESSES against a faked board, with the PATCH set observable — the only
#      layer that can show the constant is WIRED. A unit-clean normaliser nothing calls looks
#      identical to a fixed tool at layers 1-2.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
LIB="$HERE/../bin/_kb-board-lib.sh"
BCS="$HERE/../bin/board-card-start"
NDL="$HERE/../bin/next-dl"
PRC="$HERE/../bin/promote-released-cards"
_need -r "$LIB"
_need -x "$BCS"
_need -x "$NDL"
_need -r "$PRC"
# shellcheck source=/dev/null
source "$LIB"   # a pure function/constant library: sourcing it runs nothing

_mktmp_scratch --home

# ---------------------------------------------------------------------------
echo "== layer 1: the lib constant and the vendored standalone are BYTE-IDENTICAL =="
# The rule is expressed in jq TWICE and cannot be expressed once: promote-released-cards is
# vendored standalone into consumer repos and must not source the lib, so it cannot read the
# constant. What it CAN be held to is sameness. The extraction is asserted to have found exactly
# one line — none would compare an empty string and two would compare a concatenation.
prc_norm="$(awk '/^[[:space:]]*def norm:/ {print}' "$PRC")"
eq "extracted exactly one 'def norm:' from the standalone" "1" \
   "$(printf '%s\n' "$prc_norm" | awk 'NF' | wc -l | tr -d ' ')"
eq "the standalone's jq text IS KB_JQ_REF_CANON, byte for byte" \
   "$KB_JQ_REF_CANON" "${prc_norm#"${prc_norm%%[![:space:]]*}"}"
# ⛔ AND THE APOSTROPHE RULE, on the value that now travels through TWO single-quoted shell
# strings. An apostrophe inside either ends its string and re-parses the rest as shell — a
# RUNTIME failure that shellcheck does not see.
eq "KB_JQ_REF_CANON carries no apostrophe" "false" "$(has "'" "$KB_JQ_REF_CANON")"

# ---------------------------------------------------------------------------
echo "== layer 2: the DERIVED census of stored-stamp reads in lib-sourcing bins =="
# ⛔ WHAT THIS ASSERTS, stated as the predicate it actually runs and no wider. Over the
# LIB-SOURCING bins — derived by the same anchored pattern _kb-board-lib.sh's own header
# publishes, never a list — take every NON-COMMENT line mentioning `.payload.dl_number`,
# `.payload.pr_number`, `.payload.issue_number` or `.external_id`. Each such line must be
# either:
#   (a) CANON-GUARDED — the line names `KB_JQ_REF_CANON` (the jq invocation that prepends it)
#       or pipes the field through `norm` (a continuation line of such an invocation, which is
#       how a multi-line jq program spells the same thing); or
#   (b) DECLARED in the disposition set below, with the reason it does not have to be.
# Arm (a) rests on `norm` meaning the shared constant and nothing else in these bins, which is
# NOT assumed — the assertion below it is that no lib-sourcing bin defines its own `def norm:`,
# so the only definition any of these programs can be carrying is the one layer 1 pins.
# It says nothing about a reader that spells the field some other way, and nothing about the
# non-sourcing standalone (layer 1 owns that one).
#
# A stamp read is two characters of jq and nothing else objects to a raw one, so guarding today's
# call sites alone would leave the next one free to bring the fault back.
mapfile -t LIB_SOURCERS < <(grep -lE '^[[:space:]]*source "\$KB_LIB"' "$HERE/../bin/"* | sort)
eq "the lib-sourcer derivation matched bins (positive control)" "false" \
   "$([ "${#LIB_SOURCERS[@]}" -eq 0 ] && echo true || echo false)"
eq "…and it found board-card-start among them (named witness)" "true" \
   "$(has_line "$HERE/../bin/board-card-start" "$(printf '%s\n' "${LIB_SOURCERS[@]}")")"

# _census <file…> — every stored-stamp read in those files, as
# `<bin>:<line-text-with-leading-space-collapsed>`. Comment-only lines are excluded: prose naming a
# field is not a read of one.
_census() {
    grep -HnE '\.payload\.(dl_number|pr_number|issue_number)|\.external_id' "$@" \
        | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' \
        | sed -E 's|^.*/bin/|bin/|; s/^([^:]+):[0-9]+:[[:space:]]*/\1: /' | sort
}
census="$(_census "${LIB_SOURCERS[@]}")" || true   # an empty census is the next line's to report
eq "the census is non-empty (positive control)" "false" \
   "$([ -z "$census" ] && echo true || echo false)"

# THE DISPOSITION SET — one entry per census member that does NOT go through the canon, each
# with the reason it does not have to. A new member reds this file until somebody rules on it.
DISPOSITIONED=(
  # A raw read whose ONLY consumer is the operator-facing conflict message, which quotes the
  # stamp VERBATIM (`has dl_number=2026-08-23`). Normalising it would print a value the card
  # does not hold. It is never compared and never written; the line below it does the compare,
  # through the canon.
  "bin/board-card-start: curdl=\"\$(kb_xtrace_off; printf '%s' \"\$card\" | jq -r '.data.payload.dl_number // empty' 2>/dev/null)\""
  # This reads through kb_dl_int_lenient, which CONCATENATES runs on purpose; its docblock in
  # _kb-board-lib.sh names this caller. The caller is fail-CLOSED — a multi-run
  # stamp yields a non-empty int, which the already-adopted guard reads as "already adopted" and
  # REFUSES on, so there is no write and no wrong card. The cost is a diagnostic naming a DL that
  # does not exist.
  "bin/adopt-to-dl: existing_int=\"\$(kb_dl_int_lenient \"\$(kb_parse_resp \"\$card\" -r '.data.payload.dl_number // empty')\")\""
  # A DISPLAY projection: the read-back's `not-applied` line quotes what the card
  # HOLDS ("it holds payload.dl_number=null, not 77"), so it must show the stored value verbatim
  # — the same reason as the conflict message above. The COMPARE beside it, in the same function's
  # `pred`, goes through the canon (`| norm`, arm (a)), so nothing is decided off this read.
  "bin/board-card-start: dl)    proj='.card.payload.dl_number'"
  # PROJECTIONS, not correlations: kbcard renders these fields for a human or for `--json`. A
  # projection MUST show what is stored — normalising it would hide from the operator that the
  # card holds a stamp the correlating tools refuse, which is the one place they need to see it.
  "bin/kbcard: [[ -n \"\$ext_id\" ]] && echo_extra=\"\$echo_extra, external_id: (.external_id // null)\""
  "bin/kbcard: external_id: (.external_id // null),"
  "bin/kbcard: dl: .payload.dl_number, pr: .payload.pr_number,"
)
# _sort_census — the census on stdin, each line under the verdict that holds for it:
# `canon<TAB>line` (arm (a)), `declared<TAB>line` (arm (b)) or `undeclared<TAB>line`.
_sort_census() {
    local line d verdict
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        verdict=undeclared
        # Arm (a): the invocation line, or a continuation line piping the field through `norm`.
        if [ "$(has 'KB_JQ_REF_CANON' "$line")" = true ] || [ "$(has '| norm' "$line")" = true ]; then
            verdict=canon
        else
            for d in "${DISPOSITIONED[@]}"; do [ "$d" = "$line" ] && verdict=declared && break; done
        fi
        printf '%s\t%s\n' "$verdict" "$line"
    done
}
sorted="$(_sort_census <<< "$census")"
eq "every stored-stamp read is canon-guarded or DECLARED" "" "$(awk -F'\t' '$1 == "undeclared"' <<< "$sorted")"
# WHAT MAKES ARM (a) MEAN ANYTHING: `norm` in a lib-sourcing bin can only be the shared
# constant, because none of them defines one. Without this, a bin could ship its own `def norm:`
# and satisfy the census while implementing whatever it liked.
eq "no lib-sourcing bin defines its own 'def norm:'" "" \
   "$(grep -hE '^[^#]*def[[:space:]]+norm[[:space:]]*:' "${LIB_SOURCERS[@]}" || true)"
# …and the canon arm is populated, so a tree that had lost the constant entirely (every read
# falling into the disposition set) cannot satisfy the line above by having nothing to check.
eq "the census contains canon-guarded reads (positive control)" "false" \
   "$([ -z "$(awk -F'\t' '$1 == "canon"' <<< "$sorted")" ] && echo true || echo false)"
# THE GATE OVER A PLANTED TOOL. The check above is an ABSENCE, which a search that drops reads or a
# sort that accepts every line also gives. So both run over a tool whose reads are known: one
# unguarded read of each field, one line for each arm that must be let through, and a comment.
mkdir -p "$TMP/planted/bin"
cat > "$TMP/planted/bin/tool" <<'PLANTED'
# prose about .payload.dl_number is not a read
cid="$(jq -r '.payload.dl_number' <<< "$c")"
    pr="$(jq -r '.payload.pr_number' <<< "$c")"
issue="$(jq -r '.payload.issue_number' <<< "$c")"
ext="$(jq -r '.external_id' <<< "$c")"
dl="$(jq -r "$KB_JQ_REF_CANON"' .payload.dl_number' <<< "$c")"
    select((.payload.pr_number | norm) == $n)
PLANTED
printf '%s\n' "${DISPOSITIONED[0]#*: }" > "$TMP/planted/bin/board-card-start"
planted_sorted="$(_census "$TMP/planted/bin/tool" "$TMP/planted/bin/board-card-start" | _sort_census)"
eq "CONTROL: each unguarded read in a planted tool is reported, and nothing else is" \
'undeclared	bin/tool: cid="$(jq -r '"'.payload.dl_number'"' <<< "$c")"
undeclared	bin/tool: ext="$(jq -r '"'.external_id'"' <<< "$c")"
undeclared	bin/tool: issue="$(jq -r '"'.payload.issue_number'"' <<< "$c")"
undeclared	bin/tool: pr="$(jq -r '"'.payload.pr_number'"' <<< "$c")"' \
   "$(awk -F'\t' '$1 == "undeclared"' <<< "$planted_sorted" | LC_ALL=C sort)"
eq "CONTROL: …the canon-guarded reads and the declared one are let through, each by its own arm" \
   "canon 2, declared 1" \
   "$(awk -F'\t' '{ n[$1]++ } END { printf "canon %d, declared %d", n["canon"], n["declared"] }' <<< "$planted_sorted")"

# ---------------------------------------------------------------------------
# --- layer 3: the bins as PROCESSES, against a faked board -------------------------------
# shellcheck source=/dev/null
source "$HERE/_kb-api-stub.sh"
kb_stub_scrub_env
unset KB_DL_CHECKOUT_GLOBS NEXT_DL_PAGE_CAP KB_BCS_LOG
kb_stub_board_config t 42 \
    'export KB_STAGE_IN_PROGRESS=84' \
    'export KB_STAGE_BACKLOG=81' \
    'export KB_STAGE_PRIORITIZED=82' \
    'export KB_STAGE_HELD=83'
kb_stub_install

echo "== layer 3a: board-card-start — a multi-run stamp selects NO card, so nothing moves =="
# The board every branch below is run against. Cards 1 and 5 carry multi-run stamps whose FIRST
# RUN is the DL a branch names; cards 2, 3, 4 and 6 are the controls — four spellings that
# genuinely name their DL, including the JSON-number form, a legacy 3-pad and the canonical
# 4-pad. Every card is in Backlog (81) on board 42, i.e. every one of them is movable, which is
# what makes "did not move" a decision rather than a stage gate.
BCS_BOARD='{"data":[
  {"id":1,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"2026-08-23"}},
  {"id":2,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"DL-0253"}},
  {"id":3,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"093"}},
  {"id":4,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":312}},
  {"id":5,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"1.5"}},
  {"id":6,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"DL-0409"}}
],"meta":{"last_page":1,"total":6}}'
export BCS_BOARD
BCS_CARD=""
export BCS_CARD

kb_stub_route() {
    local _id _body
    case "$1 $2" in
        "GET "*/tasks/search.json*)
            printf '%s\n%s' 200 "$BCS_BOARD" ;;
        "GET "*/tasks/*.json)
            if [ -n "${BCS_CARD:-}" ]; then printf '%s\n%s' 200 "$BCS_CARD"; return 0; fi
            _id="${2##*/tasks/}"; _id="${_id%%.json}"
            _body="$(printf '%s' "$BCS_BOARD" | jq -c --argjson i "$_id" '{data: ([.data[]|select(.id==$i)]|.[0] // null)}')"
            printf '%s\n%s' 200 "$_body" ;;
        "PATCH "*/tasks/*.json)
            printf '%s\n%s' 200 '{"data":{"id":0}}' ;;
    esac
}
export -f kb_stub_route

# run_bcs <branch> — a fresh git repo checked out on <branch>, board 42 declared host-locally,
# board-card-start run as a PROCESS against the stub. A fresh repo per run because the Held-stage
# arm reads the branch reflog; nothing here depends on that, and a shared repo would make it a
# hidden input.
BCS_N=0
run_bcs() {
    local br="$1" d
    BCS_N=$((BCS_N + 1)); d="$TMP/bcsrepo$BCS_N"
    mkdir -p "$d"
    git -C "$d" init -q -b main
    git -C "$d" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
    git -C "$d" checkout -q -b "$br"
    git -C "$d" config kanban.board-id 42
    kb_stub_reset
    rm -f "$TMP/bcs.log"
    rc=0
    out="$(cd "$d" && KB_BCS_LOG="$TMP/bcs.log" "$BCS" 2>"$TMP/err")" || rc=$?
    err="$(cat "$TMP/err")"
}
# moved <id> → true/false: was card <id> PATCHed on the last run?
moved() { [ "$(kb_stub_count PATCH "/tasks/$1.json")" != 0 ] && echo true || echo false; }
# patched_body <id> — the PATCH body sent to card <id>.
patched_body() { kb_stub_bodies PATCH "/tasks/$1.json"; }

if command -v git >/dev/null 2>&1; then
    run_bcs "feature/dl2026-fix"
    eq "the run exits 0 (a hook must never block a checkout)" "0" "$rc"
    eq "the board WAS read (positive control)" "1" "$(kb_stub_count_any /tasks/search.json)"
    eq "'2026-08-23' is NOT moved by DL-2026"  "false" "$(moved 1)"
    eq "…and NO card at all was moved"         "0" "$(kb_stub_count PATCH /tasks/)"
    eq "…and the miss is LOUD, naming the DL"  "true" \
       "$(has 'branch names DL-2026 but no card carries that dl_number' "$err")"
    eq "…and it reached the durable log too"   "true" "$(has 'DL-2026' "$(cat "$TMP/bcs.log")")"

    run_bcs "feature/dl1-x"
    eq "'1.5' is NOT moved by DL-1"            "false" "$(moved 5)"
    eq "…and the miss is LOUD"                 "true" \
       "$(has 'branch names DL-1 but no card carries that dl_number' "$err")"

    echo "== layer 3b: CONTROLS — every well-formed spelling still selects and moves =="
    # Without these, a board-card-start that had stopped selecting ANYTHING would satisfy every
    # assertion above. Each control is one stored spelling that names its DL.
    run_bcs "feature/dl253-x"
    eq "control: 'DL-0253' IS moved by DL-253"   "true" "$(moved 2)"
    eq "control: …to the In Progress stage id"   "true" "$(has '"workflow_stage_id":84' "$(patched_body 2)")"
    eq "control: …and no other card moved"       "1"    "$(kb_stub_count PATCH /tasks/)"
    run_bcs "feature/dl93-x"
    eq "control: legacy 3-pad '093' IS moved by DL-93" "true" "$(moved 3)"
    run_bcs "feature/dl312-x"
    eq "control: a JSON-NUMBER 312 IS moved by DL-312" "true" "$(moved 4)"
    run_bcs "feature/dl409-x"
    eq "control: canonical 'DL-0409' IS moved by DL-409" "true" "$(moved 6)"
    run_bcs "feature/dl888-x"
    eq "control: an unrelated DL-888 moves nothing"      "0"    "$(kb_stub_count PATCH /tasks/)"
    eq "control: …and says so"                           "true" \
       "$(has 'branch names DL-888 but no card carries that dl_number' "$err")"

    echo "== layer 3c: the stamp-CONFLICT warning fires on a stamp no tool can read =="
    # Reached through the card-id FALLBACK: the branch names DL-1 and card 4242, DL-1 now selects
    # nothing, so the run falls through to the card id and the stamp step compares the card's own
    # dl_number against the branch DL. Both arms there are write-free — the stamp is only written
    # when the card carries NONE — so all that a compare of the first digit run costs is that the
    # operator is not told.
    BCS_BOARD='{"data":[
      {"id":4242,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"1.5"}}
    ],"meta":{"last_page":1,"total":1}}'
    export BCS_BOARD
    run_bcs "fix/card4242-dl1-x"
    eq "the DL falls through to the card id"          "true" \
       "$(has 'DL-1 matches no card — falling through to #4242' "$err")"
    eq "the unreadable stamp is REPORTED as a conflict" "true" \
       "$(has 'card #4242 has dl_number=1.5 but branch names DL-1 — NOT overwriting (stamp conflict)' "$err")"
    eq "…quoting the stamp VERBATIM, not a normalised form" "false" "$(has 'dl_number=1 but' "$err")"
    eq "…and NO payload stamp was written"            "false" "$(has 'dl_number' "$(patched_body 4242)")"
    eq "…while the card itself still moves"           "true"  "$(has '"workflow_stage_id":84' "$(patched_body 4242)")"

    # A second spelling of the same defect, because ONE case here is one case: a compare of the first
    # digit run is silent on any stamp whose FIRST RUN equals the branch DL, and a date-shaped stamp
    # is one that boards do hold.
    BCS_BOARD='{"data":[
      {"id":4243,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"2026-08-23"}}
    ],"meta":{"last_page":1,"total":1}}'
    export BCS_BOARD
    run_bcs "fix/card4243-dl2026-x"
    eq "a date-shaped stamp is REPORTED as a conflict too" "true" \
       "$(has 'card #4243 has dl_number=2026-08-23 but branch names DL-2026' "$err")"
    eq "…and it is not silently read as DL-2026"           "false" "$(has 'dl_number=2026 but' "$err")"

    # CONTROL — the SILENT arm, which is only reachable when the board list does not carry the
    # card the branch names (a card past the page cap, or archived out of the list). The stamp
    # and the branch agree, so there is nothing to warn about.
    BCS_BOARD='{"data":[],"meta":{"last_page":1,"total":0}}'
    BCS_CARD='{"data":{"id":4242,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"DL-0001"}}}'
    export BCS_BOARD BCS_CARD
    run_bcs "fix/card4242-dl1-x"
    eq "control: an AGREEING stamp warns about nothing" "false" "$(has 'stamp conflict' "$err")"
    eq "control: …and the card still moves"             "true"  "$(has '"workflow_stage_id":84' "$(patched_body 4242)")"
    # CONTROL — a genuinely CONFLICTING well-formed stamp still warns, exactly as before.
    BCS_CARD='{"data":{"id":4242,"board_id":42,"workflow_stage_id":81,"payload":{"dl_number":"DL-0007"}}}'
    export BCS_CARD
    run_bcs "fix/card4242-dl1-x"
    eq "control: a well-formed CONFLICT still warns"     "true"  \
       "$(has 'card #4242 has dl_number=DL-0007 but branch names DL-1' "$err")"
    BCS_CARD=""
    export BCS_CARD
else
    bad "git is not on PATH — the board-card-start process layer could not be exercised"
fi

echo "== layer 3d: next-dl — a multi-run stamp does not raise this board's DL floor =="
# The allocator, driven the way next-dl-selftest drives it: the claim endpoint answers 404 so
# the run reaches the offline scan, and a LOCAL floor of DL-0300 makes the difference an
# observable MINT rather than two identical refusals. Board floor 219 (< 300) ⇒ DL-0301; a reader
# that splits `2026-08-23` gives 2026 (> 300) ⇒ DL-2027.
_ndl_checkout="$TMP/pm-checkout"
mkdir -p "$_ndl_checkout"
printf '## DL-0300 — a local header the offline scan will find\n' > "$_ndl_checkout/CLAUDE_DECISIONS.md"
export KB_DL_CHECKOUT_GLOBS="$_ndl_checkout"

kb_stub_route() {
    case "$1 $2" in
        "POST "*/dl-sequence/claim.json)  printf '%s\n%s' 404 '{"message":"not found"}' ;;
        "GET "*/tasks/search.json*)       printf '%s\n%s' 200 "$NDL_BOARD" ;;
    esac
}
export -f kb_stub_route

run_ndl() { kb_stub_reset; rc=0; out="$("$NDL" "$@" 2>"$TMP/err")" || rc=$?; err="$(cat "$TMP/err")"; }

NDL_BOARD='{"data":[{"id":1,"payload":{"dl_number":"2026-08-23"}},{"id":2,"payload":{"dl_number":"DL-0219"}}],"meta":{"last_page":1,"total":2}}'
export NDL_BOARD
run_ndl --board t
eq "the run succeeds"                                "0" "$rc"
eq "the board WAS read (positive control)"           "1" "$(kb_stub_count_any /tasks/search.json)"
eq "'2026-08-23' does not raise the floor to 2026"   "false" "$(has 'DL-2027' "$out")"
eq "the floor is the local one, so the mint is 301"  "DL-0301" "$out"

# CONTROL — the same fixture with the multi-run card REMOVED must mint the same thing, which is
# what makes the assertion above about the guard rather than about the local floor winning
# anyway. And a board whose real floor is ABOVE the local one must still win, or this test would
# be green against a next-dl that had stopped reading the board at all.
NDL_BOARD='{"data":[{"id":2,"payload":{"dl_number":"DL-0219"}}],"meta":{"last_page":1,"total":1}}'
export NDL_BOARD
run_ndl --board t
eq "control: without the drifted card the mint is unchanged" "DL-0301" "$out"
NDL_BOARD='{"data":[{"id":2,"payload":{"dl_number":"DL-0876"}},{"id":3,"payload":{"dl_number":93}}],"meta":{"last_page":1,"total":2}}'
export NDL_BOARD
run_ndl --board t
eq "control: a well-formed board floor ABOVE the local one still wins" "DL-0877" "$out"

# The case the bin's own exit-code note now names: a board that READ cleanly and carries only
# stamps that name no DL reaches the SAME arm as a board carrying no stamp at all — it mints
# from the local sources at rc 0, rather than refusing. Asserted because the note is a claim
# about an rc, and an unrun claim about an rc is a guess.
NDL_BOARD='{"data":[{"id":1,"payload":{"dl_number":"2026-08-23"}},{"id":2,"payload":{"dl_number":"1.5"}}],"meta":{"last_page":1,"total":2}}'
export NDL_BOARD
run_ndl --board t
eq "a board of ONLY uncorrelatable stamps still mints (rc 0)" "0" "$rc"
eq "…from the local floor alone"                              "DL-0301" "$out"
eq "…and it does NOT refuse as an unreadable board would"     "false" "$(has 'could not be read at all' "$err")"

_summary reader-ref-canon-selftest
