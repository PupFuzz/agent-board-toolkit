#!/usr/bin/env python3
"""_kbc-archive-lib.py — shared plumbing for the toolkit's board-reading Python
siblings: the archive-gate half (roundtable #39) plus the board-shape readers every
one of them needs.

Two archive-time consumers ride the framework's shipped `may_archive` primitive
(`kanban_common.may_archive`): the per-card stdin gate `_kbc-may-archive.py`
(kbcard's archive-safety check) and the session-close surfacing leg
`_kbc-archive-eligible.py` (the read-only "which done cards are safe to archive"
report). BOTH need the same two pieces — (a) the version-agnostic locator for the
plugin-maintained `kanban_common`, and (b) the tri-state GitHub-state per-source
`resolve(src)` reader `may_archive` injects over. This module is the SINGLE home
for both, so the second consumer extends the primitive rather than sibling-ing a
divergent copy (canon #5).

A THIRD consumer — `_kbc-stale-blocker.py`, the session-close leg that reports an
open card citing a blocker that has since become terminal — needs neither of those
two, but does need the same two BOARD-SHAPE readers `_kbc-archive-eligible.py`
already had inline: "what lane_type / name does each of this board's stages carry"
and "which of its tasks are live". Those are hoisted here at that second real caller
(canon #5) rather than copied, because the `lane_type == "done"` classification IS
the terminal-state predicate both legs decide on — two divergent copies of it would
be two answers to one question. The file's NAME stays `_kbc-archive-lib.py`: it is a
vendorable path with existing path-loaders, so renaming it to match the widened
scope would cost every consumer a re-vendor to buy nothing.

It is NOT importable by name (its filename carries hyphens, matching its sibling
scripts); a consumer path-loads it via `importlib.util.spec_from_file_location`,
the same by-path load the reconcile hook uses for `kanban_common`.

THE PATH-LOAD CONTRACT, both halves (card#6871). A by-path load compiles the target and
CACHES the bytecode beside it — `<dir>/__pycache__/<name>.cpython-NN.pyc` — so a load
writes into whatever directory the target lives in. That is two directories neither of
which is a build tree: this file's own `bin/`, which a consumer symlinks onto PATH entry
by entry (`docs/INSTALL.md` §2), and the *framework plugin's* directory that
`load_kanban_common` reaches into. Both were measured accumulating a `__pycache__` from a
single read-only invocation. So **every `bin/*.py` ENTRY POINT sets
`sys.dont_write_bytecode = True` in its own module body**, whether or not it path-loads today
— these are one-shot CLI invocations, so the cache buys nothing to trade against that.

It has to be the ENTRY POINT that sets it, and that is why THIS file does not: the loader
writes the cache file while it COMPILES, ahead of executing the module body, so a module
setting the flag on itself is already too late for its own `.pyc`. The entry point's setting
covers this file's own load AND every load this file goes on to make.
`tests/bin-artifact-hygiene-selftest.sh` holds that rule over every `bin/*.py`.
"""
from __future__ import annotations

import glob
import importlib.util
import os
import re

# C0, DEL and U+0080–U+009F: the characters of `c0_header` in `_kb-board-lib.sh`.
_CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f]")


def display(value) -> str:
    """`value` as a report prints it, each control character as `?`. Whoever can edit a card or
    a pull request writes this text: an escape sequence in it can erase the lines above, and a
    line break can forge a line of the report. Give it one value or one finished line, never
    text whose own line breaks must stay."""
    return _CONTROL_RE.sub("?", str(value))


def resolve_kanban_common() -> "str | None":
    """Path to the plugin's bundled kanban_common.py, or None. Sources in the
    order of board-session-close resolve_reconcile_hook, targeting the examples/ copy
    the reconcile hook path-loads (never the optional user-site coord package). In the
    plugin cache this takes the last path in string order, where that one sorts by version."""
    rel = os.path.join("templates", "kanban", "examples", "kanban_common.py")
    override = os.environ.get("KBCARD_KANBAN_COMMON")
    if override:
        return override if os.path.isfile(override) else None
    for pdir in os.environ.get("PATH", "").split(os.pathsep):
        # A coord plugin bin dir names the loaded version: .../coord/<ver>/bin
        norm = pdir.rstrip("/")
        if norm.endswith("/bin") and "/agent-board-framework/coord/" in norm:
            c = os.path.join(norm[: -len("/bin")], rel)
            if os.path.isfile(c):
                return c
    home = os.path.expanduser("~")
    c = os.path.join(home, ".claude", "plugins", "marketplaces",
                     "agent-board-framework", "plugins", "coord", rel)
    if os.path.isfile(c):
        return c
    cache = sorted(glob.glob(os.path.join(
        home, ".claude", "plugins", "cache", "agent-board-framework",
        "coord", "*", rel)))
    return cache[-1] if cache else None


def load_kanban_common(path: str):
    """Path-load kanban_common under an isolated module name (never the optional
    user-site coord package)."""
    spec = importlib.util.spec_from_file_location("kanban_common_kbc", path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def make_github_state_resolver(kc, card: dict, cfg_repo: "str | None" = None):
    """Build the tri-state `resolve(src)` reader `may_archive` injects over, for
    ONE card's backing sources. Returns a callable that maps a source descriptor
    from `_card_backing_sources` to "live" (OPEN issue/PR), "terminal" (CLOSED /
    MERGED), or "unresolvable" (a read that could not determine state — 404 /
    network / a source with no GitHub handle) — the tri-state `may_archive`
    fail-closes on.

    `cfg_repo` is the caller's already-normalized (str-or-None) board/config repo,
    the authority for a single-repo board; a by-ref descriptor's own `repo` wins
    over it, and the card's derived source (payload.repo first, and only when it is a
    string containing `/`, else the URL keys — `docs/INSTALL.md` §4 states the whole
    order — via the framework's server-mirroring normalizer) is the final fallback.

    After each call, `resolve.read_error` is the reason GitHub's answer could not be read,
    or None. "unresolvable" alone does not say: it is also the answer for a source GitHub
    was never asked about."""
    card_source = kc._derive_card_source(card)

    def resolve(src):
        resolve.read_error = None
        kind, ref = src
        if kind != "by_ref":
            # A stable-id (id:<sid>) mirrors a coordination source kbcard has no
            # GitHub handle for — cannot determine liveness → fail-closed.
            return "unresolvable"
        repo = ref.get("repo") or cfg_repo or card_source
        if not repo:
            return "unresolvable"
        sub = "pr" if ref.get("kind") == "pr" else "issue"
        try:
            data = kc.gh_json([sub, "view", str(ref.get("number")),
                               "--repo", repo, "--json", "state"])
        except Exception as e:  # noqa: BLE001 — 404 / network / auth → unresolvable
            resolve.read_error = " ".join(str(e).split()) or type(e).__name__
            return "unresolvable"
        state = str((data or {}).get("state") or "").upper()
        if state == "OPEN":
            return "live"
        if state in ("CLOSED", "MERGED"):
            return "terminal"
        resolve.read_error = f"gh gave no usable state for {sub} {ref.get('number')} in {repo}"
        return "unresolvable"

    resolve.read_error = None
    return resolve


def stage_field_maps(board: dict) -> "tuple[dict, dict]":
    """({stage_id: lane_type}, {stage_id: name}) from ONE board GET's own stage shape
    (`workflows[].stages[]`).

    Stage ids are keys of the board they were read from — a caller holding more than
    one board qualifies them itself rather than merging two boards' maps blind."""
    lane: dict = {}
    name: dict = {}
    for wf in board.get("workflows") or []:
        for s in wf.get("stages") or []:
            lane[s.get("id")] = s.get("lane_type")
            name[s.get("id")] = s.get("name")
    return lane, name


def live_cards(board: dict) -> list:
    """The cards from ONE board GET that are neither archived nor deleted.

    The board GET returns every ACTIVE task by its own contract, so this filter is
    belt-and-braces on that surface — and it is exactly what makes the same call
    correct against a fixture (or a future surface) that does carry them."""
    return [t for t in (board.get("tasks") or [])
            if not t.get("archived_at") and not t.get("deleted_at")]
