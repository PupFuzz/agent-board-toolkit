#!/usr/bin/env bash
# promote-completeness-gate-selftest.sh — deterministic, network-free end-to-end checks for the
# opt-in COMPLETENESS GATE (`--require-complete`) in bin/promote-released-cards (card#10176).
#
# WHY THIS FILE EXISTS. A card's `pr_number` holds ONE pull request, so a card whose work spans
# several reaches its shipped stage on whichever part merged first — and this mover then walks it
# into the TERMINAL released stage, the one nobody re-reads, while the rest is still open or
# unreleased. The gate refuses such a card. Both directions of the gate are expensive: a card
# wrongly promoted is unrecoverable in practice, and a card wrongly refused stalls forever, so
# every refusal here is paired with the run that must still promote.
#
# ⛔ WHAT THIS FILE DOES NOT TEST — and the boundary is the design's, not this file's. The
# PREDICATE (what "complete" means, which PRs it reads, everything it cannot see) belongs to
# `bin/card-completeness` and is driven by `tests/card-completeness-selftest.sh` against a
# stubbed GitHub. Here the oracle is a SCRIPTED STUB, because what is under test is the mover's
# half: which cards it asks about, when it asks, what it does with each answer, and what it does
# when the oracle cannot answer or cannot run at all. Asserting the predicate here too would
# create a second opinion about completeness, which is the defect the split exists to prevent.
#
# THE OFF CASE IS AN ASSERTION, NOT AN ASSUMPTION. `--require-complete` absent must leave the run
# byte-identical to a run of the tool before the flag existed, which is why the first block pins
# the WHOLE summary line and the absence of every new stderr line, rather than just an rc.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
ROOT="$(cd "$HERE/.." && pwd)"
PRC="$ROOT/bin/promote-released-cards"
_need -x "$PRC"
_need -x "$ROOT/bin/card-completeness"
_mktmp_scratch --home

# shellcheck source=/dev/null
source "$HERE/_promote-curl-stub.sh"
promote_install_curl_stub "$TMP/bin"

cat > "$TMP/release-pr.json" <<'JSON'
{
  "main_branch": "main",
  "dev_branch": "trunk",
  "ref_token_regex": "DL-[0-9]+",
  "promote": {
    "board_id": 12,
    "released_stage_id": "85",
    "api_base": "https://kanban.test/api/v3",
    "source": "*"
  }
}
JSON

# Three matched cards: #1 and #2 are promotable, #3 is already at the released stage (85), which
# is what lets the ORDER of the gate against the already-released check be observed.
export BOARD_FILE="$TMP/board.json"
cat > "$BOARD_FILE" <<'JSON'
{"data":[
  {"id":1,"workflow_stage_id":51,"payload":{"dl_number":"DL-100"}},
  {"id":2,"workflow_stage_id":51,"payload":{"dl_number":"DL-101"}},
  {"id":3,"workflow_stage_id":85,"payload":{"dl_number":"DL-102"}}
],"meta":{"last_page":1,"total":3}}
JSON

export KANBAN_WRITEBACK_TOKEN=tkn
export KANBAN_EXPECTED_HOST=kanban.test
export PATCH_LOG="$TMP/patches.log"
ORACLE_ARGV="$TMP/oracle-argv.log"
export ORACLE_ARGV

# _oracle <exit-rc> <verdict-line>... — write a SCRIPTED oracle: it records its own argv and
# prints the given TSV lines. It reads nothing, so every case below is about the mover.
_oracle() {
  local rc="$1"; shift
  { printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$ORACLE_ARGV"
    local line
    for line in "$@"; do printf 'printf %%s\\\\n %s\n' "$(printf '%q' "$line")"; done
    printf 'exit %s\n' "$rc"
  } > "$TMP/oracle"
  chmod +x "$TMP/oracle"
}

# run_promote <extra-args…> — the real script over the canned board, all three DLs shipped.
# $PROMOTE_CWD — the directory the tool RUNS IN, defaulting to this test's own cwd so every call
# below is unaffected. It exists because the tool resolves the release head with `git rev-parse`
# against its CWD, so a leg about head resolution has to choose the repo that answers.
run_promote() {
  : > "$PATCH_LOG"; : > "$ORACLE_ARGV"
  rc=0
  out="$(cd "${PROMOTE_CWD:-$PWD}" && "$PRC" --config "$TMP/release-pr.json" --dls "DL-100,DL-101,DL-102" "$@" 2>"$TMP/err")" || rc=$?
  err="$(cat "$TMP/err")"
  patched="$(cat "$PATCH_LOG")"
  argv="$(cat "$ORACLE_ARGV")"
}

echo "== the gate is OFF unless asked for: the run is what it was before the flag existed =="
# RED when: any part of the gate runs unconditionally — the summary grows a count, a state line
# appears on stderr, or the oracle is consulted.
_oracle 5 "1	INCOMPLETE	#99 card-1-part-two (open)"
run_promote
eq "gate off → rc 0"                                "0"    "$rc"
eq "both promotable cards PATCHed"                  "true" "$(has '/tasks/1.json' "$patched")"
eq "  … and the second one too"                     "true" "$(has '/tasks/2.json' "$patched")"
eq "the summary line is the pre-flag one"           "true" \
   "$(has_line 'promote-released-cards: 2 moved, 1 already-released, 0 no-card, 0 failed.' "$out")"
eq "no completeness count in the summary"           "false" "$(has 'completeness' "$out")"
eq "no completeness line on stderr"                 "false" "$(has 'completeness' "$err")"
eq "the oracle was NOT consulted"                   ""     "$argv"

echo "== gate ON, every card COMPLETE: nothing changes but the report =="
# The pass side of the gate. Without it, every refusal below could be a gate that blocks on
# anything, which would stall every release instead of promoting one.
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"
eq "all complete → rc 0"                            "0"    "$rc"
eq "card #1 promoted"                               "true" "$(has '/tasks/1.json' "$patched")"
eq "card #2 promoted"                               "true" "$(has '/tasks/2.json' "$patched")"
eq "summary carries a zero refusal count"           "true" "$(has '0 completeness-refused' "$out")"
eq "the gate says it is ON, naming the oracle"      "true" "$(has "completeness-gate ON (oracle $TMP/oracle;" "$err")"
eq "no FAILED line when nothing was refused"        "false" "$(has 'REFUSED by the completeness gate' "$err")"

echo "== the oracle does not get the board token =="
# It also starts the repository's own line_obligation program, which would inherit it. The second run
# has the names that the mover itself uses already exported: bash keeps the export of such a name.
printf '#!/usr/bin/env bash\nenv | grep -c made-up-board-token > "%s"\nprintf "1\\tCOMPLETE\\t-\\n2\\tCOMPLETE\\t-\\n3\\tCOMPLETE\\t-\\n"\n' "$TMP/oracle-env" > "$TMP/oracle"
KANBAN_WRITEBACK_TOKEN=made-up-board-token run_promote --require-complete --completeness "$TMP/oracle"
eq "the run promotes, so the token was sent"        "0|true" "$rc|$(has '/tasks/1.json' "$patched")"
eq "no variable of the oracle holds the token"      "0"    "$(cat "$TMP/oracle-env")"
KANBAN_WRITEBACK_TOKEN=made-up-board-token TOKEN=x RAW_TOKEN=x AUTH_HEADER=x \
  run_promote --require-complete --completeness "$TMP/oracle"
eq "…nor when TOKEN, RAW_TOKEN and AUTH_HEADER were exported" "0|0" "$rc|$(cat "$TMP/oracle-env")"
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"

echo "== what the oracle is ASKED: the matched cards, this release's head, the integration branch =="
# The mover owns the QUESTION; a wrong question is a right answer about the wrong release.
# RED when: --release-head/--integration stop being passed, the head stops being a resolved sha,
# `.dev_branch` stops being read, or an unmatched card joins the id list.
eq "the oracle is asked once"                       "1"    "$(printf '%s\n' "$argv" | grep -c .)"
eq "  … for the matched card ids, in plan order"    "true" "$(has '--cards 1,2,3' "$argv")"
eq "  … with the release head as a resolved sha"    "true" "$(has "--release-head $(git -C "$ROOT" rev-parse HEAD)" "$argv")"
eq "  … and .dev_branch as the integration branch"  "true" "$(has '--integration trunk' "$argv")"
# The default for that key is the same one release-pr-body uses, so one key has one reading.
sed 's/"dev_branch": "trunk",//' "$TMP/release-pr.json" > "$TMP/release-pr-nodev.json"
: > "$ORACLE_ARGV"
"$PRC" --config "$TMP/release-pr-nodev.json" --dls "DL-100" --require-complete --completeness "$TMP/oracle" >/dev/null 2>&1 || true
eq "an absent .dev_branch defaults to 'dev'"        "true" "$(has '--integration dev' "$(cat "$ORACLE_ARGV")")"

echo "== the gate's ON line names the POPULATION it measured, and each value's CHANNEL =="
# ⛔ WHY THIS IS AN ASSERTION AND NOT A NICETY. `0 completeness-refused` at rc 0 is what a clean
# release looks like AND what a gate asked about the WRONG POPULATION looks like — the oracle's
# path, the one thing the line named before, cannot tell them apart. Both values that DEFINE the
# population resolve from two channels apiece and neither wrong resolution has any other symptom:
# with no --head the release head is whatever the cwd is checked out at (run from an integration
# checkout the window is `dev...dev`, empty, so clause (b) has nothing to find), and `.dev_branch`
# is read from the PR-EDITABLE .release-pr.json, which `bin/release-artifacts-check` does NOT
# guard — it guards `promote.source`, `ref_token_regex` and `card_token_regex` — so a PR setting
# it to the release branch empties the window permanently. This is the same rule `docs/INSTALL.md`
# §4 already states for this tool's other two-source resolution.
# RED when: either value, or either channel, stops being printed on the ON line.
_gate_on() { printf '%s\n' "$1" | sed -n '/completeness-gate ON/p'; }
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"
ON="$(_gate_on "$err")"
eq "control: an ON line was printed at all"         "false" "$([ -z "$ON" ] && echo true || echo false)"
eq "it carries the resolved release head"           "true" \
   "$(has "release head $(git -C "$ROOT" rev-parse HEAD)" "$ON")"
eq "  … and the CHANNEL that head came from"        "true" "$(has "no --head passed" "$ON")"
eq "it carries the integration branch"              "true" "$(has 'integration branch trunk' "$ON")"
eq "  … and the CHANNEL that branch came from"      "true" \
   "$(has "from $TMP/release-pr.json .dev_branch" "$ON")"
# REPORTED, not recited: both values and both channels must MOVE with the run they describe, or
# the line is a constant that happens to read true today.
#
# ⛔ THE SECOND COMMIT IS BUILT HERE, NOT BORROWED FROM THE CHECKOUT. Showing the head MOVES needs
# two distinct commits that both RESOLVE, and the ambient checkout cannot be assumed to hold two:
# CI clones this repo at depth 1, where `HEAD~1` is `fatal: unknown revision`. ⚠ That failure is
# not the empty string — `git rev-parse` ECHOES THE UNRESOLVABLE ARGUMENT to stdout and exits 128,
# so `$( )` yields the literal `HEAD~1`, the tool is handed `--head HEAD~1`, `require_value` is
# satisfied, and the gate line reads `release head <UNRESOLVED> from --head` while the assertion
# expects `release head HEAD~1`. Measured both ways: red in CI run 35932847181, and reproduced
# locally in a `--depth 1` clone. A scratch repo makes the two-commit property THIS TEST'S, so the
# leg measures the tool instead of the checkout's fetch depth.
HEADREPO="$TMP/headrepo"
git init -q "$HEADREPO"
_headrepo_commit() { git -C "$HEADREPO" -c user.email=selftest@invalid -c user.name=selftest \
                       commit -q --allow-empty -m "$1"; }
_headrepo_commit first;  HEAD_PREV="$(git -C "$HEADREPO" rev-parse HEAD)"
_headrepo_commit second; HEAD_NOW="$(git -C "$HEADREPO" rev-parse HEAD)"
# CONTROL: the fixture only demonstrates a MOVE if the two commits actually differ and both
# resolve — a repo that silently produced one commit twice would make every check below tautological.
eq "control: the scratch repo holds TWO distinct commits" "false" \
   "$([ "$HEAD_PREV" = "$HEAD_NOW" ] && echo true || echo false)"
# The BEFORE arm, in the SAME repo as the after arm, so the flag is the only thing that changes
# between them — against the ambient checkout above, cwd and flag moved together.
PROMOTE_CWD="$HEADREPO" run_promote --require-complete --completeness "$TMP/oracle"
ON="$(_gate_on "$err")"
eq "  … with no --head it reports THAT repo's head"  "true" \
   "$(has "release head $HEAD_NOW from the working tree HEAD" "$ON")"
PROMOTE_CWD="$HEADREPO" run_promote --require-complete --completeness "$TMP/oracle" --head "$HEAD_PREV"
ON="$(_gate_on "$err")"
eq "an explicit --head moves the reported head"     "true" \
   "$(has "release head $HEAD_PREV from --head" "$ON")"
eq "  … and the working-tree channel is gone"       "false" "$(has 'no --head passed' "$ON")"
"$PRC" --config "$TMP/release-pr-nodev.json" --dls "DL-100" --require-complete \
       --completeness "$TMP/oracle" >/dev/null 2>"$TMP/err" || true
ON="$(_gate_on "$(cat "$TMP/err")")"
eq "a DEFAULTED integration branch says so"         "true" \
   "$(has 'integration branch dev from the built-in default' "$ON")"
eq "  … and does not claim the config channel"      "false" "$(has '.dev_branch' "$ON")"

echo "== INCOMPLETE: that card is refused BY NAME, its siblings still promote =="
# RED when: an INCOMPLETE verdict is treated as a warning, or one refusal aborts the whole run.
_oracle 5 "1	INCOMPLETE	#99 card-1-part-two (open); #98 card-1-docs (merged to trunk, not in the release head)" "2	COMPLETE	-" "3	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"
eq "an incomplete card → rc 5"                      "5"    "$rc"
eq "the incomplete card is NOT PATCHed"             "false" "$(has '/tasks/1.json' "$patched")"
eq "its complete sibling still is"                  "true" "$(has '/tasks/2.json' "$patched")"
eq "the refusal names the card"                     "true" "$(has '(#1): INCOMPLETE' "$err")"
eq "  … and the PRs the oracle named"               "true" "$(has '#99 card-1-part-two (open)' "$err")"
eq "  … and says why a terminal move is refused"    "true" "$(has 'partial implementation' "$err")"
eq "the summary counts the refusal"                 "true" "$(has '1 completeness-refused' "$out")"
eq "  … and does not count it as a move"            "true" "$(has '1 moved' "$out")"
eq "a FAILED line names the count and the remedy"   "true" "$(has '1 card(s) were REFUSED by the completeness gate' "$err")"

echo "== UNMEASURED is refused too: a silence is not an answer =="
# RED when: any not-COMPLETE verdict falls through to a move — the whole point is that "no
# unreleased PR names this card" and "the PRs could not be read" must not read the same.
_oracle 6 "1	UNMEASURED	the open-PR read of acme/widget returned HTTP 403" "2	UNMEASURED	x" "3	UNMEASURED	x"
run_promote --require-complete --completeness "$TMP/oracle"
eq "unmeasured → rc 5"                              "5"    "$rc"
eq "nothing was PATCHed"                            ""     "$patched"
eq "the refusal carries the oracle's own reason"    "true" "$(has 'returned HTTP 403' "$err")"
eq "  … and names the silence it refuses on"        "true" "$(has 'the same silence' "$err")"
eq "the summary counts both refusals"               "true" "$(has '2 completeness-refused' "$out")"

echo "== a card the oracle SILENTLY OMITTED is UNMEASURED, never promoted =="
# The failure that would un-gate a terminal write: an answer sheet missing a row must not read
# as a clean row. RED when: complete_verdict's END arm is dropped, or a missing line defaults.
_oracle 0 "2	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"
eq "the omitted card is not PATCHed"                "false" "$(has '/tasks/1.json' "$patched")"
eq "  … and says no verdict came back for it"       "true"  "$(has 'returned no verdict for this card' "$err")"
eq "the card that WAS answered is promoted"         "true"  "$(has '/tasks/2.json' "$patched")"
eq "rc 5"                                           "5"     "$rc"

echo "== an oracle that cannot run is an UNANSWERED QUESTION, not an absent problem =="
# RED when: a missing or failing oracle degrades to "no gate" — which is the silent-green the
# flag exists to remove, and worse than not having the flag, because the log says gate ON.
run_promote --require-complete --completeness "$TMP/not-a-file"
eq "a non-executable oracle → rc 5"                 "5"    "$rc"
eq "nothing was PATCHed"                            ""     "$patched"
eq "the refusal names the path it looked at"        "true" "$(has "not executable at $TMP/not-a-file" "$err")"
eq "  … and how to proceed anyway"                  "true" "$(has 'drop --require-complete' "$err")"
_oracle 2 "1	COMPLETE	-"
run_promote --require-complete --completeness "$TMP/oracle"
eq "an oracle REFUSING to run (rc 2) → rc 5"        "5"    "$rc"
eq "  … its own COMPLETE line is discarded"         ""     "$patched"
eq "  … and the exit status is reported"            "true" "$(has 'refused to run, exit 2' "$err")"

echo "== the oracle is a SIBLING of the mover, resolved from the script's own path =="
# It is vendored into a consumer's bin/ and run from the repo root, so $PWD cannot decide this.
# RED when: the default path is built from $PWD, or from a hardcoded directory.
mkdir -p "$TMP/vendor/bin"
cp "$PRC" "$TMP/vendor/bin/promote-released-cards"
printf '#!/usr/bin/env bash\ntouch "%s"\nprintf "1\\tCOMPLETE\\t-\\n"\n' "$TMP/sibling-ran" > "$TMP/vendor/bin/card-completeness"
chmod +x "$TMP/vendor/bin/card-completeness"
rm -f "$TMP/sibling-ran"; : > "$PATCH_LOG"
rc=0; "$TMP/vendor/bin/promote-released-cards" --config "$TMP/release-pr.json" --dls "DL-100" --require-complete >/dev/null 2>&1 || rc=$?
eq "the sibling oracle was executed"                "true" "$([ -f "$TMP/sibling-ran" ] && echo true || echo false)"
eq "  … and its COMPLETE verdict promoted the card" "true" "$(has '/tasks/1.json' "$(cat "$PATCH_LOG")")"
eq "  … rc 0"                                       "0"    "$rc"

echo "== ORDER: the gate runs after already-released and the stage guard, before --dry-run =="
# Each earlier check answers a different question, and the operator acts differently on each:
# an idempotent re-run must keep reading as "already released" rather than as a refusal, and a
# preview must show the refusal the real run would make instead of a move it would not.
_oracle 5 "1	INCOMPLETE	#99 card-1-part-two (open)" "2	INCOMPLETE	#97 card-2-part-two (open)" "3	INCOMPLETE	#96 card-3-x (open)"
run_promote --require-complete --completeness "$TMP/oracle" --shipped-stages 51
eq "the already-released card reads already-released" "true" "$(has '(#3): already released' "$out")"
eq "  … not as a completeness refusal"              "false" "$(has '(#3): INCOMPLETE' "$err")"
run_promote --require-complete --completeness "$TMP/oracle" --shipped-stages 99
eq "a stage-guarded card reads stage-guarded"       "true" "$(has '(#1): current stage 51 not in a Shipped-class' "$err")"
eq "  … not as a completeness refusal"              "false" "$(has '(#1): INCOMPLETE' "$err")"
run_promote --require-complete --completeness "$TMP/oracle" --dry-run
eq "a dry run shows the refusal"                    "true" "$(has '(#1): INCOMPLETE' "$err")"
eq "  … and does not preview a move of it"          "false" "$(has '(#1): would move' "$out")"
eq "  … and PATCHes nothing, gate or no gate"       ""     "$patched"
eq "  … rc 5"                                       "5"    "$rc"

echo "== --completeness is a value-taking flag like every other =="
rc=0; err="$("$PRC" --config "$TMP/release-pr.json" --dls DL-100 --completeness "" 2>&1)" || rc=$?
eq "--completeness \"\" → rc 2"                     "2"    "$rc"
eq "  … named, never read as absent"                "true" "$(has '--completeness requires a non-empty value' "$err")"
rc=0; err="$("$PRC" --config "$TMP/release-pr.json" --dls DL-100 --completeness 2>&1)" || rc=$?
eq "trailing --completeness → rc 2"                 "2"    "$rc"
eq "  … no set -u unbound-variable leak"            "false" "$(has 'unbound variable' "$err")"
# --require-complete takes NO value: a following argument must still be parsed as an argument.
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
run_promote --require-complete --dry-run --completeness "$TMP/oracle"
eq "--require-complete consumes no argument"        "0"    "$rc"
eq "  … the flag after it still took effect"        "true" "$(has '(dry-run)' "$out")"

echo "== the LINE OBLIGATION: .line_obligation + .lines are passed to the oracle, and named on the ON line =="
# The mover owns passing the declaration; card-completeness owns what clause (c) decides.
# RED when: the oracle path or a `lines` entry stops being passed, a line is passed without the
# oracle, the ON line stops naming them, or a malformed declaration is gated on in part.
_cfg_with() { jq "$1" "$TMP/release-pr.json" > "$TMP/release-pr-lines.json"; }
_cfg_with '. + {line_obligation: "bin/line-obligation",
                lines: [{integration: "registry/dev", release: "registry/main"},
                        {integration: "hotfix/dev", release: "hotfix/main"}]}'
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
_run_lines() {
  : > "$ORACLE_ARGV"; rc=0
  err="$("$PRC" --config "$TMP/release-pr-lines.json" --dls "DL-100" --dry-run "$@" 2>&1 >/dev/null)" || rc=$?
  argv="$(cat "$ORACLE_ARGV")"
}
_run_lines --require-complete --completeness "$TMP/oracle"
eq "the oracle is passed the obligation path"       "true" "$(has '--line-obligation bin/line-obligation' "$argv")"
eq "  … and every declared line, in order"          "true" \
   "$(has '--line registry/dev:registry/main --line hotfix/dev:hotfix/main' "$argv")"
eq "  … beside the primary pair"                    "true" "$(has '--integration trunk' "$argv")"
ON="$(_gate_on "$err")"
eq "the ON line names the obligation and its channel" "true" \
   "$(has "line obligation bin/line-obligation from $TMP/release-pr-lines.json .line_obligation" "$ON")"
eq "  … and the primary line it measured"           "true" "$(has 'lines: trunk (release head ' "$ON")"
eq "  … and every declared line"                    "true" \
   "$(has 'registry/dev (release registry/main), hotfix/dev (release hotfix/main)' "$ON")"
_cfg_with '. + {lines: [{integration: "registry/dev", release: "registry/main"}]}'
_run_lines --require-complete --completeness "$TMP/oracle"
eq "lines WITHOUT line_obligation: nothing is passed" "false" "$(has '--line' "$argv")"
eq "  … and the ON line says nothing of lines"      "false" "$(has 'line obligation' "$(_gate_on "$err")")"
# A clause (c) refusal is not described as a PR the release lacks. RED when: the refusal or the
# remedy keeps the PR-only wording under a declared obligation.
_cfg_with '. + {line_obligation: "bin/line-obligation", lines: [{integration: "registry/dev", release: "registry/main"}]}'
_oracle 5 "1	INCOMPLETE	line registry/dev not landed (no commit reachable from refs/remotes/origin/registry/main carries a Lands: trailer naming card-1)"
_run_lines --require-complete --completeness "$TMP/oracle"
eq "a clause (c) refusal names the line obligation" "true" "$(has '(#1): INCOMPLETE — PR(s) this release does not contain, or a product line the card owes' "$err")"
eq "  … and its remedy names landing on the line"   "true" "$(has 'land the card on each line it owes' "$err")"
_oracle 0 "1	COMPLETE	-" "2	COMPLETE	-" "3	COMPLETE	-"
for _bad in '. + {line_obligation: "/abs/line-obligation"}' '. + {line_obligation: "bin/../../x"}' \
            '. + {line_obligation: ""}' '. + {line_obligation: 7}' \
            '. + {line_obligation: "bin/o", lines: [{integration: "registry/dev"}]}' \
            '. + {line_obligation: "bin/o", lines: {integration: "a", release: "b"}}'; do
  _cfg_with "$_bad"
  _run_lines --require-complete --completeness "$TMP/oracle"
  eq "config error [$_bad] → rc 2, oracle not asked" "2|" "$rc|$argv"
done
unset _bad
_cfg_with '. + {line_obligation: "/abs/line-obligation"}'
_run_lines
eq "gate OFF: even a malformed declaration is not read" "0" "$rc"

_summary "promote-completeness-gate-selftest"
