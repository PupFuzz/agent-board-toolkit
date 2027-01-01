# shellcheck shell=bash
# _kbc-fake-common.sh — what the kbc-*-selftest.sh files share. Source it after `_selftest-prelude.sh`, HERE set.
# shellcheck disable=SC2034  # read by the selftests that source this file
LIB="$HERE/../bin/_kbc-archive-lib.py"
_need -r "$LIB"
command -v python3 >/dev/null || { echo "selftest: python3 not found" >&2; exit 1; }

# Without a GH_TOKEN the framework's own gh_json reads the operator's stored one.
export GH_TOKEN=faketoken

# _real_kanban_common — the path of the framework's module, or nothing where the plugin is not installed.
# Call it before `_mktmp_scratch --home`: the plugin is found through HOME.
_real_kanban_common() {
    python3 - "$LIB" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("lib", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.resolve_kanban_common() or "")
PY
}

# _note_real_pass_skipped <cases> — the last line of a run that had no framework module.
_note_real_pass_skipped() {
    echo "  SKIP $1 over the framework's own may_archive — NOT RUN: plugin kanban_common not found on this host"
}

# _standin_primitives — the archive gate of `kanban_common`, for a host without the plugin. Its answers and
# reasons are those of the real one, except that _derive_card_source reads no URL.
# A case that needs a URL belongs to the pass over the real module only.
_standin_primitives() {
    cat <<'PY'
import json, subprocess

def _card_backing_sources(card):
    ids = [t[3:] for t in card.get("tags") or [] if t.startswith("id:")][:1]
    out = [("stable_id", sid) for sid in ids if sid]
    p = card.get("payload") or {}
    for kind in ("pr", "issue"):
        if p.get(f"{kind}_number") is not None:
            out.append(("by_ref", {"kind": kind, "number": p[f"{kind}_number"], "repo": p.get("repo")}))
    return out
def _source_key(src):
    return repr(src)
def _derive_card_source(card):
    repo = ((card or {}).get("payload") or {}).get("repo")
    return repo.strip().lower() if isinstance(repo, str) and "/" in repo else None
def gh_json(args):
    r = subprocess.run(["gh", *args], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr.strip())
    return json.loads(r.stdout)
def may_archive(card, resolve, surviving_cards=None):
    sources = _card_backing_sources(card)
    if not sources:
        return True, "no backing source"
    twins = [_source_key(s) for c in surviving_cards or []
             if c.get("id") != card.get("id") and not c.get("archived_at")
             for s in _card_backing_sources(c)]
    for src in sources:
        state = resolve(src)
        if state == "terminal" or _source_key(src) in twins:
            continue
        kind, ref = src
        label = f"id:{ref}" if kind == "stable_id" else f"{ref['kind']} {ref['repo'] or ''}#{ref['number']}"
        if state == "live":
            return False, f"source live ({label}) and no surviving twin — archive blocked"
        return False, f"source unresolvable ({label}) and no surviving twin — archive withheld (fail-closed)"
    return True, "all backing sources terminal or twin-covered"
PY
}

# _fake_io — the config, token and HTTP surface of `kanban_common`, without a network.
# The selftest appends its own KanbanClient(FakeClient), with the reads its boards need.
_fake_io() {
    cat <<'PY'
import json, os

def load_config():
    return json.loads(os.environ["FAKE_CONFIG"])
def load_token():
    return "faketoken"
def kanban_base_url():
    return "http://fake.invalid"
def kanban_tls_verify():
    return False
class FakeClient:
    def __init__(self, *a, **k):
        pass
PY
}
