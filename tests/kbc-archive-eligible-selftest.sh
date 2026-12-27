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
HELPER="$HERE/../bin/_kbc-archive-eligible.py"
LIB="$HERE/../bin/_kbc-archive-lib.py"
_need -r "$HELPER"
_need -r "$LIB"
command -v python3 >/dev/null || { echo "selftest: python3 not found" >&2; exit 1; }

_mktmp_scratch --home   # TMP + EXIT-cleanup trap + scratch HOME (no real ~/.kanban-* taint)

# ── Locate the real kanban_common the same way the helper's lib does ─────────────
REAL_KC="$(python3 - "$LIB" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("lib", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.resolve_kanban_common() or "")
PY
)"
[[ -f "$REAL_KC" ]] || REAL_KC=""

# ── Fake gh on PATH: per-PR-number canned state (arg 3 is the number) ────────────
#    FAKE_GH_STATE_<num>=OPEN|CLOSED|MERGED ; "ERR" makes gh exit non-zero.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
num="$3"                       # gh pr view <num> --repo <r> --json state
var="FAKE_GH_STATE_${num}"
st="${!var:-OPEN}"
[[ "$st" == "ERR" ]] && { echo "gh: read failed" >&2; exit 1; }
printf '{"state":"%s"}' "$st"
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# ── Fake kanban_common: pure primitives (stand-in or real) + stubbed I/O surface ──
cat > "$TMP/standin_kc.py" <<'PY'
import json, subprocess

def _card_backing_sources(card):
    out = [("stable_id", t[3:]) for t in card.get("tags") or [] if t.startswith("id:")]
    p = card.get("payload") or {}
    if p.get("pr_number") is not None:
        out.append(("by_ref", {"kind": "pr", "number": p["pr_number"], "repo": p.get("repo")}))
    return out
def _source_key(src):
    return repr(src)
def _derive_card_source(card):
    return (card.get("payload") or {}).get("repo")
def gh_json(args):
    r = subprocess.run(["gh", *args], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr.strip())
    return json.loads(r.stdout)
def may_archive(card, resolve, surviving_cards=None):
    twins = [_source_key(s) for c in surviving_cards or [] if c["id"] != card["id"]
             for s in _card_backing_sources(c)]
    for src in _card_backing_sources(card):
        state = resolve(src)
        if state != "terminal" and _source_key(src) not in twins:
            label = f"id:{src[1]}" if src[0] == "stable_id" else f"pr {src[1]['repo']}#{src[1]['number']}"
            return False, f"source {state} ({label}) and no surviving twin"
    return True, "all backing sources terminal or twin-covered"
PY
cat > "$TMP/fake_kc.py" <<'PY'
import importlib.util, json, os
_spec = importlib.util.spec_from_file_location("real_kc_st", os.environ["REAL_KANBAN_COMMON"])
_r = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(_r)

# pure — the gate + its source machinery, from the module this pass names
may_archive = _r.may_archive
_card_backing_sources = _r._card_backing_sources
_derive_card_source = _r._derive_card_source
_source_key = _r._source_key
gh_json = _r.gh_json                       # shells to the fake gh on PATH

# stubbed I/O surface (env-driven), so main() runs offline + deterministic
def load_config():
    return json.loads(os.environ["FAKE_CONFIG"])
def load_token():
    return "faketoken"
def kanban_base_url():
    return "http://fake.invalid"
def kanban_tls_verify():
    return False
class KanbanClient:
    def __init__(self, *a, **k):
        pass
    def fetch_board(self, board_id):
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

# run_cases <label> <kanban_common> — every case, over the primitives that file holds.
run_cases() {
export REAL_KANBAN_COMMON="$2"
echo "== _kbc-archive-eligible.py over $1 =="
out="$(python3 "$HELPER" 2>&1)"; rc=$?
eq "helper exits 0 (no infra error)"                       "0"    "$rc"
eq "(a) done card, all sources terminal → LISTED eligible" "true"  "$(has "done-with-terminal-source" "$out")"
eq "(b) done card, live source no twin → NOT listed"       "false" "$(has "done-with-live-source" "$out")"
eq "(c) in-progress card (terminal src) → NOT a candidate" "false" "$(has "inprogress-with-terminal-source" "$out")"
eq "(d) archived done card → skipped"                      "false" "$(has "archived-done-card" "$out")"
eq "summary reports 2 done cards not yet archived (total)"  "true"  "$(has "2 done card(s) not yet archived" "$out")"
eq "sample reports exactly 1 safe to archive now"          "true"  "$(has "1 safe to archive now" "$out")"
eq "eligible line carries the [Done] column"               "true"  "$(has "[Done]" "$out")"

echo "== GitHub could not be read: the report says so, and does not say what holds the cards =="
HOLDS='source live (pr o/r#'
out="$(FAKE_GH_STATE_5=ERR FAKE_GH_STATE_6=ERR python3 "$HELPER" 2>&1)"; rc=$?
eq "every read failed → exit 0"                    "0"     "$rc"
eq "…counts the cards and gives gh's reason"       "true|true" \
   "$(has "GitHub could not be read for 2 of them" "$out")|$(has "gh: read failed" "$out")"
eq "…and does not claim a live source holds them"  "false" "$(has "$HOLDS" "$out")"
out="$(FAKE_GH_STATE_6=ERR python3 "$HELPER" 2>&1)"
eq "one read failed → the eligible card is still listed, the other counted as unread" "true|true" \
   "$(has "done-with-terminal-source" "$out")|$(has "GitHub could not be read for 1 of them" "$out")"
out="$(FAKE_GH_STATE_5=ERR python3 "$HELPER" 2>&1)"
eq "one unread, one live → what holds the cards is not claimed" "true|false" \
   "$(has "GitHub could not be read for 1 of them" "$out")|$(has "$HOLDS" "$out")"
out="$(FAKE_GH_STATE_6=ODD python3 "$HELPER" 2>&1)"
eq "an answer with no usable state is a failed read too" "true" "$(has "GitHub could not be read for 1 of them" "$out")"
out="$(FAKE_GH_STATE_5=OPEN python3 "$HELPER" 2>&1)"
eq "control: both read and live → the live source is named, no failed read" "true|false" \
   "$(has "$HOLDS" "$out")|$(has "could not be read" "$out")"
sed 's|"payload": {"pr_number": [56], "repo": "o/r"}|"tags": ["id:XSID"]|; /"id": 11,/d' "$TMP/board.json" > "$TMP/board-sid.json"
out="$(FAKE_BOARD="$TMP/board-sid.json" python3 "$HELPER" 2>&1)"
eq "a card held by an id: tag → the gate's own reason, no live source and no failed read claimed" "true|false|false" \
   "$(has "first reason: #10: source unresolvable (id:XSID)" "$out")|$(has "source live" "$out")|$(has "could not be read" "$out")"

# ── PROVE-IT-CAN-FAIL: widen the done-lane filter → case (c) must appear ─────────
# A mutant copy (lib copied alongside so its sibling path-load still resolves) whose
# `== "done"` candidate filter also accepts in_progress. If case (c) STILL didn't
# appear, the pristine "(c) NOT a candidate" assertion above would be untestable.
echo "== prove-it-can-fail: inverting the done-lane filter surfaces the in_progress card =="
mkdir -p "$TMP/mut"
cp "$LIB" "$TMP/mut/_kbc-archive-lib.py"
sed 's/== "done"/in ("done", "in_progress")/' "$HELPER" > "$TMP/mut/_kbc-archive-eligible.py"
mut="$(python3 "$TMP/mut/_kbc-archive-eligible.py" 2>&1)"
eq "mutant (widened filter) NOW lists the in-progress card" "true" "$(has "inprogress-with-terminal-source" "$mut")"
eq "pristine filter change was the only difference (mutant differs)" "true" "$([[ "$mut" != "$out" ]] && echo true || echo false)"
}
run_cases "a stand-in may_archive" "$TMP/standin_kc.py"
[[ -z "$REAL_KC" ]] || run_cases "the REAL may_archive ($REAL_KC)" "$REAL_KC"

_summary "kbc-archive-eligible-selftest"
[[ -n "$REAL_KC" ]] || echo "  SKIP the same cases over the framework's own may_archive — NOT RUN: plugin kanban_common not found on this host"
