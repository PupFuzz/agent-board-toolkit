#!/usr/bin/env bash
# kbc-archive-eligible-selftest.sh — network-free checks for the read-only
# _kbc-archive-eligible.py session-close leg: its done-lane candidate FILTER, the
# archived-card skip, and that it lists exactly the terminal cards the shipped
# `may_archive` gate reports eligible. It exercises the helper's main() through a
# FAKE `kanban_common`, twice over the same cases: with a stand-in for the pure
# primitives (may_archive / _derive_card_source / gh_json), which every host can run,
# and with the framework's REAL ones (canon #9 — validate on the real surface). Both
# STUB the I/O surface (load_config / load_token / KanbanClient.fetch_board /
# kanban_base_url / kanban_tls_verify) so the run is deterministic + offline. GitHub
# state is driven by a fake `gh` keyed PER PR NUMBER (so one board fetch can carry a
# terminal AND a live source at once). When the plugin's kanban_common cannot be
# located (a bare CI runner with no plugin cache) the second pass is skipped, and the
# last line of the output says so.
#
# PROVE-IT-CAN-FAIL: the done-lane filter is load-bearing. Case (c) (an in-progress
# card with a terminal source) is asserted ABSENT from the output; the final block
# runs a MUTANT copy of the helper whose done-lane filter is widened to also accept
# in_progress, and asserts case (c) then APPEARS — so the pristine "absent" assertion
# is one that can go red, not a decoration.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbc-fake-common.sh"
HELPER="$HERE/../bin/_kbc-archive-eligible.py"
_need -r "$HELPER"

REAL_KC="$(_real_kanban_common)"
_mktmp_scratch --home   # TMP + EXIT-cleanup trap + scratch HOME (no real ~/.kanban-* taint)

# ── Fake gh on PATH: per-PR-number canned state (arg 3 is the number) ────────────
#    FAKE_GH_STATE_<num>=OPEN|CLOSED|MERGED ; "ERR" makes gh exit non-zero.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
num="$3"                       # gh pr view <num> --repo <r> --json state
var="FAKE_GH_STATE_${num}"
st="${!var:-OPEN}"
[[ "$st" == "ERR" ]] && { echo "gh: ${FAKE_GH_ERR:-read failed}" >&2; exit 1; }
printf '{"state":"%s"}' "$st"
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# ── Fake kanban_common: pure primitives (stand-in or real) + stubbed I/O surface ──
_standin_primitives > "$TMP/standin_kc.py"
{ _fake_io; cat <<'PY'; } > "$TMP/fake_kc.py"
import importlib.util
_spec = importlib.util.spec_from_file_location("real_kc_st", os.environ["REAL_KANBAN_COMMON"])
_r = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(_r)

# pure — the gate + its source machinery, from the module this pass names
may_archive = _r.may_archive
_card_backing_sources = _r._card_backing_sources
_derive_card_source = _r._derive_card_source
_source_key = _r._source_key
gh_json = _r.gh_json                       # shells to the fake gh on PATH

class KanbanClient(FakeClient):
    def fetch_board(self, board_id):
        if os.environ.get("FAKE_BOARD_ERR"):
            raise RuntimeError(os.environ["FAKE_BOARD_ERR"])
        with open(os.environ["FAKE_BOARD"]) as f:
            return json.load(f)
PY
export KBCARD_KANBAN_COMMON="$TMP/fake_kc.py"

# ── Fake board: two stages (done / in_progress) + the four case cards ───────────
cat > "$TMP/board.json" <<'EOF'
{
  "workflows": [{"stages": [
    {"id": 1, "name": "In Progress", "lane_type": "in_progress"},
    {"id": 2, "name": "Done", "lane_type": "done"}
  ]}],
  "tasks": [
    {"id": 10, "name": "done-with-terminal-source",       "workflow_stage_id": 2, "payload": {"pr_number": 5, "repo": "o/r"}},
    {"id": 11, "name": "done-with-live-source",            "workflow_stage_id": 2, "payload": {"pr_number": 6, "repo": "o/r"}},
    {"id": 12, "name": "inprogress-with-terminal-source",  "workflow_stage_id": 1, "payload": {"pr_number": 7, "repo": "o/r"}},
    {"id": 13, "name": "archived-done-card", "archived_at": "2026-07-01T00:00:00Z", "workflow_stage_id": 2, "payload": {"pr_number": 8, "repo": "o/r"}}
  ]
}
EOF
export FAKE_BOARD="$TMP/board.json"
export FAKE_CONFIG='{"kanban":{"boards":[{"key":"test","board_id":"100","repo":"o/r"}]}}'

# case (a) terminal source → CLOSED (eligible); (b) live → OPEN (blocked, no twin);
# (c) in_progress card's source terminal (would be eligible IF it were a candidate);
# (d) archived card's source terminal (irrelevant — the card is skipped).
export FAKE_GH_STATE_5=CLOSED
export FAKE_GH_STATE_6=OPEN
export FAKE_GH_STATE_7=CLOSED
export FAKE_GH_STATE_8=CLOSED

# report [<helper>] — run the helper (or a copy of it); sets out. Every run must exit 0: what
# GitHub could not answer belongs in the report, and the session close reads any other status as
# an incomplete one.
report() {
    local rc=0
    out="$(python3 "${1:-$HELPER}" 2>&1)" || rc=$?
    [[ "$rc" -eq 0 ]] || bad "the helper exited $rc: $out"
}

# run_cases <label> <kanban_common> — every case, over the primitives that file holds.
run_cases() {
export REAL_KANBAN_COMMON="$2"
echo "== _kbc-archive-eligible.py over $1 =="
report
eq "(a) done card, all sources terminal → LISTED eligible" "true"  "$(has "done-with-terminal-source" "$out")"
eq "(b) done card, live source no twin → NOT listed"       "false" "$(has "done-with-live-source" "$out")"
eq "(c) in-progress card (terminal src) → NOT a candidate" "false" "$(has "inprogress-with-terminal-source" "$out")"
eq "(d) archived done card → skipped"                      "false" "$(has "archived-done-card" "$out")"
eq "summary reports 2 done cards not yet archived (total)"  "true"  "$(has "2 done card(s) not yet archived" "$out")"
eq "sample reports exactly 1 safe to archive now"          "true"  "$(has "1 safe to archive now" "$out")"
eq "eligible line carries the [Done] column"               "true"  "$(has "[Done]" "$out")"

echo "== GitHub could not be read: the report says so, and does not say what holds the cards =="
HOLDS='source live (pr o/r#'
FAKE_GH_STATE_5=ERR FAKE_GH_STATE_6=ERR report
eq "every read failed → counts the cards and gives gh's reason" "true|true" \
   "$(has "GitHub could not be read for 2 of them" "$out")|$(has "gh: read failed" "$out")"
eq "…and does not claim a live source holds them"  "false" "$(has "$HOLDS" "$out")"
FAKE_GH_STATE_6=ERR report
eq "one read failed → the eligible card is still listed, the other counted as unread" "true|true" \
   "$(has "done-with-terminal-source" "$out")|$(has "GitHub could not be read for 1 of them" "$out")"
FAKE_GH_STATE_5=ERR report
eq "one unread, one live → what holds the cards is not claimed" "true|false" \
   "$(has "GitHub could not be read for 1 of them" "$out")|$(has "$HOLDS" "$out")"
FAKE_GH_STATE_6=ODD report
eq "an answer with no usable state is a failed read too" "true" "$(has "GitHub could not be read for 1 of them" "$out")"
FAKE_GH_STATE_5=OPEN report
eq "control: both read and live → the live source is named, no failed read" "true|false" \
   "$(has "$HOLDS" "$out")|$(has "could not be read" "$out")"
sed 's|"payload": {"pr_number": [56], "repo": "o/r"}|"tags": ["id:XSID"]|; /"id": 11,/d' "$TMP/board.json" > "$TMP/board-sid.json"
FAKE_BOARD="$TMP/board-sid.json" report
eq "a card held by an id: tag → the gate's own reason, no live source and no failed read claimed" "true|false|false" \
   "$(has "first reason: #10: source unresolvable (id:XSID)" "$out")|$(has "source live" "$out")|$(has "could not be read" "$out")"

echo "== text from the board or GitHub cannot move, erase or add a line of the report =="
# A card title that ends its line and writes a whole false one after it.
FORGED='    #999  Forged safe card  [Done]  — all backing sources terminal or twin-covered'
jq --arg forged "$FORGED" '
    .workflows[0].stages[1].name = "Do\u001b[2Kne"
    | .tasks = [(.tasks[0] | .name = ("real title, é 日本 👩‍💻\n" + $forged + "\n")),
                (.tasks[0] | .id = 14 | .name = "\u001b[1A\u001b[2Kesc \u009b1A\u007f end")]
' "$TMP/board.json" > "$TMP/board-ctl.json"
FAKE_BOARD="$TMP/board-ctl.json" report
eq "a line break in a title adds no line: the false row is not a line of its own" "0" "$(grep -cxF -- "$FORGED" <<<"$out" || :)"
eq "…it stays in the card's own row, as ?, and accents, CJK and emoji are unchanged" "true" \
   "$(has $'\n    #10  real title, é 日本 👩‍💻?'"$FORGED?  [Do?[2Kne]  — " "$out")"
eq "escape codes in a title and a column name are printed as ?" "0|true" \
   "$(_ctl_count "$out")|$(has $'\n    #14  ?[1A?[2Kesc ?1A? end  [Do?[2Kne]  — ' "$out")"
eq "control: the count sees the characters in the titles" "4" "$(_ctl_count "$(jq -r '.tasks[].name' "$TMP/board-ctl.json")")"
jq '.tasks = [.tasks[1] | .tags = ["id:X\u001b[2K\nSID"] | del(.payload)]' "$TMP/board.json" > "$TMP/board-ctl.json"
FAKE_BOARD="$TMP/board-ctl.json" report
eq "…and in the reason that holds a card" "0|true" \
   "$(_ctl_count "$out")|$(has 'first reason: #11: source unresolvable (id:X?[2K?SID)' "$out")"
FAKE_GH_ERR=$'no\e[2K access' FAKE_GH_STATE_5=ERR FAKE_GH_STATE_6=ERR report
eq "…and in GitHub's own error" "0|true" "$(_ctl_count "$out")|$(has 'no?[2K access' "$out")"
rc=0; out="$(FAKE_BOARD_ERR=$'board\e[2K\ndown' python3 "$HELPER" 2>&1)" || rc=$?
eq "…and in a board read error, at the exit status it had" "2|0|true" \
   "$rc|$(_ctl_count "$out")|$(has 'board read FAILED — board?[2K?down' "$out")"

# ── PROVE-IT-CAN-FAIL: widen the done-lane filter → case (c) must appear ─────────
# A mutant copy (lib copied alongside so its sibling path-load still resolves) whose
# `== "done"` candidate filter also accepts in_progress. If case (c) STILL didn't
# appear, the pristine "(c) NOT a candidate" assertion above would be untestable.
echo "== prove-it-can-fail: inverting the done-lane filter surfaces the in_progress card =="
mkdir -p "$TMP/mut"
cp "$LIB" "$TMP/mut/_kbc-archive-lib.py"
sed 's/== "done"/in ("done", "in_progress")/' "$HELPER" > "$TMP/mut/_kbc-archive-eligible.py"
report "$TMP/mut/_kbc-archive-eligible.py"
eq "mutant (widened filter) NOW lists the in-progress card" "true" "$(has "inprogress-with-terminal-source" "$out")"
}
echo "== the Python filter and c0_header of the shared shell library give the same text =="
# Every code point up to U+02FF, then some from further up.
python3 -c 'import json; print(json.dumps("".join(map(chr, range(0x300))) + "\u2028日本👩‍💻"))' > "$TMP/chars.json"
by_jq="$(jq -c "$(bash -c 'source "$1"; printf %s "$KB_JQ_C0_DEFS"' _ "$HERE/../bin/_kb-board-lib.sh") c0_header" "$TMP/chars.json")"
by_py="$(python3 - "$LIB" "$TMP/chars.json" <<'PY' | jq -c .
import importlib.util, json, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("lib", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(json.dumps(m.display(json.load(open(sys.argv[2])))))
PY
)"
eq "both replace the same characters" "$by_jq" "$by_py"
eq "control: 65 of them, beside the one question mark in the text" "66|false" \
   "$(jq -r 'explode | map(select(. == 63)) | length' <<<"$by_py")|$([[ "$by_py" == "$(jq -c . "$TMP/chars.json")" ]] && echo true || echo false)"

run_cases "a stand-in may_archive" "$TMP/standin_kc.py"
[[ -z "$REAL_KC" ]] || run_cases "the REAL may_archive ($REAL_KC)" "$REAL_KC"

_summary "kbc-archive-eligible-selftest"
[[ -n "$REAL_KC" ]] || _note_real_pass_skipped "the same cases"
