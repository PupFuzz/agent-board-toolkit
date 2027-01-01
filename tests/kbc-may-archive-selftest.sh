#!/usr/bin/env bash
# kbc-may-archive-selftest.sh — network-free checks for the _kbc-may-archive.py
# archive-gate shim: its tri-state GitHub resolver (OPEN→live, CLOSED/MERGED→
# terminal, gh error→unresolvable/fail-closed), repo derivation, twin awareness, and
# the noprimitive fail-loud path. The same cases run over a stand-in for the framework's
# may_archive, which every host can run, and over the REAL one (canon #9 — validate on
# the real surface), with a FAKE `gh` on PATH. Where the plugin's kanban_common cannot be
# located (a bare CI runner) the second pass is skipped, and the last line of the output
# says so.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbc-fake-common.sh"
SHIM="$HERE/../bin/_kbc-may-archive.py"
_need -r "$SHIM"

REAL_KC="$(_real_kanban_common)"
_mktmp_scratch --home   # TMP + EXIT-cleanup trap + scratch HOME
_standin_primitives > "$TMP/standin_kc.py"

# ── Fake gh on PATH: reads a per-run canned state from $FAKE_GH_STATE ───────────
#    FAKE_GH_STATE=OPEN|CLOSED|MERGED|<empty> ; "ERR" makes gh exit non-zero (404/net).
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ "${FAKE_GH_STATE:-}" == "ERR" ]] && { echo "gh: not found" >&2; exit 1; }
printf '{"state":"%s"}' "${FAKE_GH_STATE:-OPEN}"
GH
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
export FAKE_GH_STATE=OPEN   # must be EXPORTED so the fake gh subprocess reads it

# gate <req-json> — run the shim; prints "<token>\t<reason>".
gate() { printf '%s' "$1" | python3 "$SHIM"; }
tok()  { printf '%s' "$1" | cut -f1; }

echo "== _kbc-may-archive.py — noprimitive fail-loud when the primitive is absent =="
out="$(KBCARD_KANBAN_COMMON=/nonexistent/kanban_common.py gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}}}')"
eq "unresolvable primitive → noprimitive token" "noprimitive" "$(tok "$out")"
eq "noprimitive names may_archive"              "true"        "$(has "may_archive" "$out")"

# run_cases <label> <kanban_common> — every case that both modules can answer.
run_cases() {
    export KBCARD_KANBAN_COMMON="$2"
    echo "== resolver tri-state over $1 =="

    # A card whose only backing source is a LIVE PR, no twin → BLOCKED (live).
    FAKE_GH_STATE=OPEN
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}},"surviving_cards":[]}')"
    eq "live PR, no twin → blocked"        "blocked" "$(tok "$out")"
    eq "blocked reason says 'live'"        "true"    "$(has "source live" "$out")"

    # CLOSED / MERGED PR → terminal → archivable.
    FAKE_GH_STATE=CLOSED
    eq "closed PR → ok (terminal)"  "ok" "$(tok "$(gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}},"surviving_cards":[]}')")"
    FAKE_GH_STATE=MERGED
    eq "merged PR → ok (terminal)"  "ok" "$(tok "$(gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}},"surviving_cards":[]}')")"

    # gh error (404 / network) → unresolvable → fail-CLOSED → blocked.
    FAKE_GH_STATE=ERR
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}},"surviving_cards":[]}')"
    eq "gh error → blocked (fail-closed)"     "blocked" "$(tok "$out")"
    eq "reason says unresolvable/fail-closed" "true|true" \
       "$(has "source unresolvable (pr o/r#5)" "$out")|$(has "fail-closed" "$out")"

    # Live PR WITH a surviving by-ref twin (same pr in another live card) → archivable.
    FAKE_GH_STATE=OPEN
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":5,"repo":"o/r"}},
                 "surviving_cards":[{"id":2,"payload":{"pr_number":5,"repo":"o/r"}}]}')"
    eq "live PR WITH surviving twin → ok"  "ok" "$(tok "$out")"

    # Source-less card → archivable, and gh is NEVER consulted (ERR would else block).
    FAKE_GH_STATE=ERR
    eq "source-less card → ok (no gh call)" "ok" "$(tok "$(gate '{"card":{"id":1,"payload":{}},"surviving_cards":[]}')")"

    # A null / absent card (fetch returned .data:null — trashed / permission-limited /
    # edge card) must not be read as the source-less `{}`, which is archivable. The reason
    # is asserted too: without its own guard the shim can still print `noprimitive`, for a
    # card that made the primitive crash.
    FAKE_GH_STATE=OPEN
    local req
    for req in '{"card":null,"surviving_cards":[]}' '{"surviving_cards":[]}'; do
        out="$(gate "$req")"
        eq "no card object → noprimitive (fail-closed), and says so: $req" "noprimitive|true" \
           "$(tok "$out")|$(has "got no card object" "$out")"
    done

    # stable-id (id:<sid>) source with no twin → unresolvable (kbcard can't map it) → blocked.
    FAKE_GH_STATE=OPEN
    out="$(gate '{"card":{"id":1,"tags":["id:TASK-9"],"payload":{}},"surviving_cards":[]}')"
    eq "id:<sid> source, no twin → blocked" "blocked" "$(tok "$out")"

    # Config repo (stdin) supplies the repo when neither descriptor nor url carries one.
    FAKE_GH_STATE=CLOSED
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":7}},"repo":"PupFuzz/agent-board-toolkit","surviving_cards":[]}')"
    eq "config repo used when card has none → ok" "ok" "$(tok "$out")"

    # No repo anywhere → unresolvable → blocked (fail-closed), though gh would say CLOSED.
    FAKE_GH_STATE=CLOSED
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":7}},"surviving_cards":[]}')"
    eq "by-ref with no resolvable repo → blocked (fail-closed)" "blocked" "$(tok "$out")"
}

run_cases "a stand-in may_archive" "$TMP/standin_kc.py"
if [[ -n "$REAL_KC" ]]; then
    run_cases "the REAL may_archive ($REAL_KC)" "$REAL_KC"

    # No payload.repo, but a pr_url → source derived via the framework normalizer; gh
    # returns CLOSED → ok proves the repo was found AND gh was consulted (a derivation
    # miss would be unresolvable → blocked).
    FAKE_GH_STATE=CLOSED
    out="$(gate '{"card":{"id":1,"payload":{"pr_number":7,"pr_url":"https://github.com/PupFuzz/agent-board-toolkit/pull/7"}},"surviving_cards":[]}')"
    eq "repo derived from pr_url → ok (terminal)" "ok" "$(tok "$out")"
fi

_summary "kbc-may-archive-selftest"
[[ -n "$REAL_KC" ]] || _note_real_pass_skipped "the same cases, and the repo from a pr_url,"
