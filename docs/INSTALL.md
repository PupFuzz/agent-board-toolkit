# agent-board-toolkit — new install

Follow top to bottom. Every command is copy-pasteable; placeholders are in `<angle brackets>` or `ALL_CAPS`. Expected output is shown after each verify step.

## 0. Prerequisites

```bash
for c in bash curl jq git gh ps timeout; do command -v "$c" >/dev/null && echo "ok: $c" || echo "MISSING: $c"; done
```
All must print `ok:`. (`gh` is only needed for tools that touch GitHub — `board-session-close`, `dependabot-deploy-reconcile`, and `gh-code-search`, which is a thin guarded wrapper around `gh api search/code` and refuses at rc 2 without it. `release-pr-body` asks GitHub which pull request each commit of the release is, so a body needs `curl` and a token with `pull-requests: read` on the repo — `GITHUB_TOKEN`, else `GH_TOKEN`, else the one `gh auth login` stored — and every commit of the range already pushed; with no answer it refuses at rc 2. It also needs `git fetch` access to `origin` — it resolves **both ends** of the release range from the remote: the baseline from the remote's release branch, since the local one is stale by design under the branch-off-dev flow, and the head from the remote's integration branch, since the local one lags every merge that lands after a release worktree is cut. Each leg has its own explicit override — `--base <tag>` and `--head <ref>` — and each skips only its own leg's fetch, so `--manifest` and `--card-manifest`, which ask GitHub nothing, run offline when given both. An explicit ref must still **resolve in the checkout**: the flag says which ref to use, not that a ref this repo does not have should be read as an empty range, so a `--base`/`--head` naming no commit here is refused at rc 2 rather than generating a body and a `shipped-cards` manifest that list nothing.)

Two of these, and `python3` (not in the loop above — check it with `command -v python3`), are **not** fatal if missing, so they are listed to be checked rather than assumed:

- **`ps`** — `dependabot-deploy-reconcile` reads the whole process table to decide whether the tree it inspects is the one actually running. Without it that tool reports an instrument failure rather than a wrong answer.
- **`python3`** — `next-dl`'s offline `max+1` scan reads local decision logs through `bin/_decision-log.py`, and refuses to mint without it (its atomic claim does not need it); `dl-collision-gate` refuses to run without it.
- **`timeout`** (coreutils) — bounds the checks of `board-session-close` that read a board, GitHub or a work tree, at 60 seconds each. **macOS ships no `timeout` by default**, and the MSYS/Git-Bash install in §2 may not either. When it is absent the checks still run, and the report says once that they run **unbounded**: one that gets no answer can hang the report. Install coreutils (`brew install coreutils` provides `gtimeout`; symlink or alias it as `timeout`) to get the bound back.


## 1. Get the toolkit

```bash
# Option A — clone (recommended; makes upgrades a `git pull`):
git clone <agent-board-toolkit-remote-url> ~/agent-board-toolkit
# Option B — if you were handed a copy, just place it at ~/agent-board-toolkit
cat ~/agent-board-toolkit/VERSION    # confirm you have it, e.g. -> 0.1.0
```

## 2. Put the tools on your PATH (agent host)

Symlink each tool into a directory already on your `PATH` (e.g. `~/.local/bin`). Symlinks (not copies) keep the host on the single source — upgrades are then just step §1's `git pull`.

> **This block is the ONE OWNER of the `PATH` symlink loop.** Every other place in this repository that tells you to run it — [`UPGRADE.md`](UPGRADE.md) §2 and §6, the *Worked example* at the end of this file, `agent-board-toolkit-runtime-check`'s remediation lines — points here instead of re-spelling it. The one deliberate exception is [`VERSIONING.md`](../VERSIONING.md) step 11, which links a **different** source checkout (a release-pinned one) and so cannot be a pointer; `tests/path-link-recipe-selftest.sh` executes both copies against a fixture and reds if a third appears, or if either stops refusing a non-regular-file entry.

```bash
mkdir -p ~/.local/bin
for t in ~/agent-board-toolkit/bin/*; do [ -f "$t" ] || { echo "skipped (not a regular file): $t" >&2; continue; }; ln -sfn "$t" ~/.local/bin/"$(basename "$t")"; done
hash -r
command -v kbcard    # -> /home/<you>/.local/bin/kbcard  (a symlink into ~/agent-board-toolkit/bin)
```

> **`[ -f "$t" ]` and `-n` are load-bearing — do not simplify them away.** `bin/` is globbed, so
> whatever is in it becomes a `PATH` entry, and `ln -sf` **dereferences a symlink-to-directory
> instead of replacing it**: it creates the new link *inside* the target and exits **0**. Both
> guards close one end of that:
> - **`[ -f "$t" ]` skips a source entry that is not a regular file.** Without it, a directory
>   in `bin/` (a `__pycache__/` left by a python helper is the one that has really happened —
>   and it is **gitignored**, so `git status` shows nothing) is linked onto `PATH` on the first
>   run, and on the **second** run the loop links that `PATH` entry back through itself and
>   plants `bin/__pycache__/__pycache__ -> bin/__pycache__` — a symlink cycle **inside your
>   toolkit checkout** — at rc 0, silently. Measured: run 1 rc 0, run 2 rc 0 with the cycle
>   present. The skip is announced on stderr rather than silent, so an entry that does not get
>   linked is named; a clean `bin/` prints nothing.
> - **`-n` on the `ln` closes the same shape at the *destination* end.** If `~/.local/bin/<tool>`
>   is itself a symlink to a directory, plain `ln -sf` puts the link inside that directory and
>   exits 0, so the tool never appears on `PATH` while the install reports success. `-n` replaces
>   the link instead. It is a no-op on every ordinary destination, so re-running stays idempotent.
>
> **One residual, stated rather than implied:** a destination that is a **real** directory (not a
> symlink to one) is still written into, by `ln -sfn` exactly as by `ln -sf` — `-n` is defined over
> symlinks, and measured on GNU coreutils 9.4 that case is rc 0 with the link created inside. It is
> left open deliberately: it needs a directory in your `PATH` dir named exactly after a toolkit
> tool, and unlike the case above it is **loud at first use** (the `PATH` entry is a directory, so
> the command does not run) rather than silent forever.
>
> **The framework's own install arm (`install-linked-bin.sh` — what `/coord:init` and
> `/coord:update` run against this same `bin/`) guards BOTH ends, as of coord plugin `v0.50.0`, read
> on 2026-09-09.** Its destination guard refuses a `~/.local/bin/<tool>` that is a directory or a
> symlink-to-directory and it links with `ln -sfn`; and its source glob carries the same `[ -f ]`
> filter this loop does, naming every skipped entry on stderr — a comment block above it records the
> decision and names `__pycache__/` as the case it was written for, i.e. exactly the case measured
> below.
>
> **That is a CHANGE, and the history is what makes the guard above legible rather than decorative.**
> That source glob was once unguarded (`items=("$srcabs"/*)`, no `[ -f ]`), so a directory in `bin/`
> was **linked onto `PATH` on run 1 at rc 0** and then, on run 2, that same destination guard fired
> on the symlink-to-directory run 1 had itself planted and **hard-failed the whole install**
> (`RESULT=NOT_INSTALLED … #install-arm-failed rc=1`) — measured on GNU coreutils 9.4 with a
> `__pycache__/` in the source `bin/`. The gap was fixed upstream in the plugin, and `card#7234`,
> which tracked it from here, is closed.
>
> **So `[ -f "$t" ]` above is no longer covering a shape the framework arm misses — it is the only
> guard on its OWN path, which is the reason to keep it.** This block is run BY HAND and inherits
> nothing from that arm: a reader running it on a seat with an older coord plugin, or with no coord
> plugin at all, gets whatever this loop does and nothing else. **The version pin is deliberate** —
> the claim this passage replaces was written in flat present tense about another project's code, so
> it went stale silently when that project fixed it, and a reader had no way to tell a current claim
> from a retired one without re-deriving it. **Anything in `bin/` that is not a regular file is not
> installed** — today that set is empty (every `bin/` entry is a regular file), so on a clean
> checkout both paths install exactly the same tools.

> **⚠ Windows / MSYS / Git-Bash: `ln -s` silently produces COPIES, not symlinks** (native
> mingw64 has no default symlink capability), and any manual `cp` install has the same
> effect. A copies install **works, but changes the upgrade contract**: `git pull` no longer
> refreshes the installed tools — you MUST re-run the loop above after **every** toolkit
> upgrade, or your on-PATH tools silently keep running the old version (a peer's Windows
> adopter hit exactly this verifying v0.13.0; it has re-occurred on every bump since).
> **A copies install also needs the toolkit's `hooks` folder beside the folder that holds the
> tools**, and that folder must be copied again after every upgrade like the tools. Without it
> `install-board-hooks` run from `PATH` stops at `hook source missing`, and the line it gives you
> for a committed hook runs nothing. For tools in `~/.local/bin`:
> `mkdir -p ~/.local/hooks && cp ~/agent-board-toolkit/hooks/* ~/.local/hooks/`. The tools' folder
> must be named `bin` for this to work.
> The same applies to a **pinned second checkout/worktree** topology (symlinks pointing at a
> checkout detached at a release tag): the pin does not advance with the dev clone. In both
> topologies, when verifying a fix or a security advisory, **inspect what `~/.local/bin`
> resolves to — never the checkout you edited**: `readlink -f ~/.local/bin/kbcard`. The
> `agent-board-toolkit-drift-check` tool catches stale vendored copies in repos; the
> `agent-board-toolkit-runtime-check` tool is that guard for the PATH install itself —
> run it after any upgrade (`board-snapshot` runs it quietly at SessionStart), and it FAILS
> LOUD on a stale pin, stale copies, or a mixed-runtime split (cards #4351/#4361). It compares
> copies with your `~/agent-board-toolkit*` folder. If you have several, it only warns that it
> cannot verify the copies: run it with `--reference <folder>`, naming the one you install from.

## 3. Host config (once per host) — REQUIRED

The tools read the API base from `~/.kanban-host.env` (board-independent — one per host, shared by every board on it). `kbcard` **fails fast** if it's missing, so set it first:

```bash
cp ~/agent-board-toolkit/examples/kanban-host.env.example ~/.kanban-host.env
chmod 600 ~/.kanban-host.env
# edit KBCARD_API to point at your kanban host, e.g. https://kanban.example.com/api/v3
# and set KANBAN_EXPECTED_HOST to that host (see below)
```

**Also export `KANBAN_EXPECTED_HOST`** here (the host part of `KBCARD_API`, e.g. `kanban.example.com`). There is **no baked default**, and it is now load-bearing for the whole toolkit rather than for the two token-sending guards alone:

- **Every tool preflights the api base it resolved.** Before a token file is even located, the host of the resolved `KBCARD_API` must equal `KANBAN_EXPECTED_HOST` or be a subdomain of it. Otherwise the run **refuses at setup**: `kbcard`, `dl-a0-backfill-triaged`, `dl-a1-register-field` and `adopt-to-dl` exit `2`; `next-dl` warns and skips the board check; `board-stats` exits `1`; `board-snapshot` prints a `SKIPPED` line and stays non-blocking. **An unset or empty `KANBAN_EXPECTED_HOST` refuses too** — with nothing declared, no host is recognised. The predicate is the **host alone**, so an `http://127.0.0.1:8000/api/v3` install passes this preflight as long as it declares `KANBAN_EXPECTED_HOST=127.0.0.1`.
  - **One tool is an exception, and it is the card-movement hook.** `board-card-start` guards the api base it is about to send the token to with the *second* guard below, which requires **`https://`** as well as the host — so on a plaintext `http://` board that hook **fail-softs and moves no card** (`api_base '…' failed the https-host trust guard`), while every other tool runs normally. A plaintext local board is therefore a supported install for reading and for `kbcard`, but card automation on checkout will not run on it. If you need the hook, terminate TLS in front of the board and point `KBCARD_API` at the `https://` URL — **and note that TLS does not arm it:** since card#9845 `hooks/post-checkout` calls the mover only in a repo armed with `git config kanban.automove-on-checkout true`, so on an unarmed repo the hook moves no card on a perfectly good `https://` board either ([`HOOKS.md` § Arm it per repo](HOOKS.md#arm-it-per-repo--unset-means-off-card9845)).
- **It is also the anti-exfiltration guard's expected host** — the local `board-card-start` post-checkout hook (and any locally-run `promote-released-cards`) **refuses to send the writeback token** unless the api base it resolved is `https://` on this host. Without it, `board-card-start` fail-softs (no card move). Each of those two tools resolves that base from **outside** the repo when the committed `.release-pr.json` `api_base` is a scrubbed placeholder, which it normally is: the hook falls back to `KBCARD_API` from this file, and `promote-released-cards` reads `$KANBAN_API_BASE` (§4). Neither fallback skips the guard — a base from either source is validated identically.

This is the local counterpart to the CI-side `KANBAN_EXPECTED_HOST` in §4/§5; one setting here lets card automation reach the board from every repo on the host — whether the checkout hook calls the mover at all is still each repo's own arming ([`HOOKS.md` § Arm it per repo](HOOKS.md#arm-it-per-repo--unset-means-off-card9845)). (CI jobs set it in their own env, not from this file.)

> **If a tool suddenly refuses with `api base host '…' is not '…'`, read it as a question about `~/.kanban-host.env`, not about the tool.** Either the host you meant is not the one declared — fix whichever line is wrong — or something rewrote that file. The refusal names both ways out. When it shows the host as `***`, the tool cannot tell the host from a password and prints neither. The address holds a login with a raw `/`, `?` or `#`, or, with or without a login, a space, a Windows line end or an `@` in the path. Correct `KBCARD_API`: remove any space or Windows line end; in a login, write `/` as `%2F`, `?` as `%3F` and `#` as `%23`; write `@` as `%40` in a login or a path.

**Also export `BSC_WORKTREES` if you use `board-session-close`**: the folders of your local checkouts, separated by `:` as in `PATH`.

```bash
export BSC_WORKTREES="$HOME/src/app:$HOME/src/api"
```

`board-session-close` looks for local branches, git hooks and open pull requests in these folders only. Without the setting it uses the five folders that `_bsc_load_checkouts` in `bin/board-session-close` lists, which fit the toolkit's own development host. It names each folder that holds no checkout, and says so when it inspected none. A value in the environment wins over the one in this file.

## 3b. Per-board config + token

Each board you manage needs one env file and one token file. The `--board <name>` flag selects `~/.kanban-<name>-board.env`.

```bash
# a) board IDs — copy the template and fill in YOUR board's numeric IDs:
cp ~/agent-board-toolkit/examples/kanban-board.env.example ~/.kanban-<name>-board.env
chmod 600 ~/.kanban-<name>-board.env
# how to find the IDs is documented inline in that file (workflows/card_types/custom_fields endpoints).
# ⛔ read the DECLARED TYPES box in that file before you fill in the KB_CF_* ids — the ids are
#    only half of what a board needs, and the other half is not in this file (see the box below).

# b) token — a file containing ONLY the bearer token (no quotes, no export):
printf '%s' '<YOUR_API_TOKEN>' > ~/.kanban-<name>-token
chmod 600 ~/.kanban-<name>-token

# c) point KBCARD_TOKEN_FILE at this board's token file:
echo 'export KBCARD_TOKEN_FILE="$HOME/.kanban-<name>-token"' >> ~/.kanban-<name>-board.env
```

> ⛔ **A custom field's DECLARED TYPE is a board-setup prerequisite, and getting it wrong breaks the board at first use — silently, until the first write.** kanban validates every payload value against its field's declared type, per board, so a contract-fixed key declared with a type that does not accept what these tools *write* rejects every write to it. The one that bites: **`dl_number` must be declared `string`.** Every writer of it — `kbcard --dl`, `next-dl`, `adopt-to-dl`, `dl-a1-register-field` — stamps the canonical `DL-NNNN` **string** through one renderer, so a **`number`**-typed `dl_number` answers every one of those writes `422 {"message":"Must be a number."}`. Its mirror image is just as real, and is why "declare everything string" is not a safe default: **`pr_number` / `issue_number` must be declared `number`**, because `kbcard` coerces a numeric value to a JSON number before the write and a `string`-typed field rejects that with `Must be a string.`
>
> ⚠ **The by-ref correlation index does not catch a wrong `dl_number` type** — it canonicalizes a ref by stripping non-digits, so it resolves from *either* type. A healthy-looking index is why the wrong declaration survives setup, not evidence that it is right.
>
> **Check what your board actually declares** — `kbcard --board <name> field list` prints each field's `key` **and `type`**. On a DL board, the `dl-a1-register-field` tool both declares `dl_number` correctly on a fresh board and **refuses** on a board that already declares it wrong, printing the remedy. **Fixing a wrong declaration does not cost a delete-and-recreate** — per `kbcard field retype`'s contract the server converts the definition and every stored value in one transaction, issuing no delete: `kbcard --board <name> field retype --field dl_number --to string --restamp-dl` (`--restamp-dl` rewrites the converted values to the canonical `DL-NNNN` form; without it a card holding `305` becomes the string `"305"`, which a custom-field DSL filter spelled `DL-0305` does not match).

> `KBCARD_API` is **board-independent** — set it **once** in `~/.kanban-host.env` (§3), not here. A board env that sets it is **refused** (as of v0.14.0) rather than silently honored, with a message naming the file. What "refused" means per tool: `kbcard`, `dl-a0-backfill-triaged`, `dl-a1-register-field`, and `adopt-to-dl` **exit 2 and do nothing**; `next-dl` **warns and skips the board check**, then still mints from its offline scan (fail-soft by design — but that scan is non-atomic, so fix the board env rather than rely on it; since card#7214 the degrade also prints the cause, and `next-dl --require-counter` refuses at **rc 4** instead of minting from it). `board-snapshot` and `board-card-start` never read a board env's `KBCARD_API` at all, so they ignore one.

> **Token-file precedence**, uniform across every tool: **this board env's `KBCARD_TOKEN_FILE` > `~/.kanban-host.env`'s > an ambient one > the coord credential store's `[kanban] api_token_file` pointer.** So a per-board token set here wins over a host-level default — that is the point of setting it here — and any of the three DECLARED tiers wins over the store, which is discovered rather than declared for this board. (One exception: `board-card-start` consults a board env's token only for a repo whose board id comes from a repo-local `git config kanban.board-id` — see [HOOKS.md](HOOKS.md).)
>
> **The board id has ONE source: this board env's `KB_BOARD_ID`** (card#10385). An exported `KB_BOARD_ID` is never a tier — it used to lose silently to this file's value, or, where the file set none, win while this file still supplied the stage and type ids, putting a card on one board in another board's stage. Every tool that resolves its board through the shared `kb_resolve_env` ignores it and prints `⚠ ignoring the inherited KB_BOARD_ID=…` when it differs from the id this file declares. A board env that declares none is refused (`rc 2`, no request) by every `kbcard` verb and by the other tools that load a board through the shared loader (the card#10385 entry in [`CHANGELOG.md`](CHANGELOG.md) names them), because an empty id does not fail on the wire: an external-ref lookup scoped to no board searches every board the token can see. (`next-dl` names the missing key and skips its board check instead; `board-snapshot` reports that board as unread.) `kbcard create-card` names the board on stderr on every success (`card <id> created on board <n>`). Choose a board with `--board <name>` or `KBCARD_BOARD_ENV` (below).
>
> **Every other key this file owns has the same one source** (card#10858): `KB_STAGE_*`, `KB_TYPE_*`, `KB_USER_*`, `KB_SWIMLANE_*`, `KB_CF_*`, `KB_A1_*`, `KB_WORKFLOW_ID`, `KB_TYPING_MODE`, `KB_MINT_BAR`, `KB_TITLE_BAR` and `KB_TWIN_BOARDS`. The shared `kb_resolve_env` (and `board-snapshot`) clear any your shell exported, or `~/.kanban-host.env` set, before this file is sourced — this file `export`s its keys, so a shell that sourced one board's env would otherwise carry that board's ids into a run against another. A column, type alias or seat this file does not declare is therefore refused (or, for a type, tagged) rather than resolved to the other board's id.
>
> ⛔ **There is no baked default. Step (c) above is REQUIRED unless the host env declares one, or the coord credential store points at one.** A board for which no tier names a token file is **refused**, with a message naming the board env and the exact line to add. `~/.kanban-dev-token` was a baked default until card#7245, and being one file for every board that had not set its own is what made a single overwrite of it take every board down at once.
>
> **The fourth tier is a POINTER SOMEBODY WROTE, not a default (card#7316).** If `${COORD_CREDENTIALS:-~/.config/coord/credentials.ini}` declares
>
> ```ini
> [kanban]
> api_token_file = ~/.kanban-dev-token
> ```
>
> then a board that declares nothing resolves through that pointer instead of being refused — so a host whose credential store already holds this secret does not have to keep a second copy of it for this toolkit to find. Three things to know before relying on it:
>
> - **It is POINTER-ONLY.** An *inline* `api_token =` value in that file is **refused**, with a message naming the pointer form, and its value is never read or echoed. That file is also the first thing anyone greps when auth breaks, so a value in it lands in transcripts; the toolkit will not become a second consumer of that form.
> - **It is board-independent.** The store holds one `[kanban] api_token_file`, so every board that declares nothing resolves the same file. A board that must not share it declares its own `KBCARD_TOKEN_FILE` — which wins, because the discovery is last.
> - **A host with no such store behaves exactly as before**: no message, no change, the same refusal. Point `COORD_CREDENTIALS` at a non-existent path to turn the tier off deliberately.

> ⛔ **MIGRATING ONTO THE POINTER MEANS DELETING THE COPY, and that step is the one an install forgets.** Dropping step (c)'s `KBCARD_TOKEN_FILE` line so the store's pointer resolves does **not** remove `~/.kanban-<name>-token`: the file stays on the box holding a live token, out of whatever rotates the store's, and nothing about the running install looks any different. Delete it in the same sitting — `rm ~/.kanban-<name>-token` — or, if you are keeping the per-board token, leave step (c) in place and let the pointer stay shadowed. **That shadowed-pointer install is supported, and the check below reports it as a `⚠` at rc 0 — reported, never a finding that gates**: a store whose kanban token belongs to the framework's own tooling while this seat's boards declare their own is exactly that shape, and the `⚠` says so in its own words. It becomes the `✗` arm only when the shadowed file holds the **same** token a board already resolves, which is the redundant copy this box is about.
>
> **`agent-board-toolkit-runtime-check` reports a seat that is carrying more than one (card#8376),** so this is a state you find out about rather than one you have to remember. **Its population is every DECLARED source** — this process's `KBCARD_TOKEN_FILE`, `~/.kanban-host.env`, every `~/.kanban-*-board.env`, the store's pointer — **plus every file matching the literal glob `~/.kanban-*-token`.** That second half is what sees the copy in the box above: dropping step (c) removes the only declaration naming it, so a declared-only check would report a seat carrying two tokens as `ok`. It compares what they hold **by digest, internally** — over the content its READERS see, so the file step (b)'s `printf '%s'` wrote with no trailing newline and the same secret an editor terminated — with LF or CRLF — are ONE credential here, exactly as they are to every tool:
>
> - **the same token in two files ⇒ ✗ and rc 1**, naming the file to delete and the one to keep (the store's pointer wins that choice, since the store already manages it) — and where the file to delete is one **no source this check walks declares**, `rm` is the whole remedy, because there is no config line to drop or repoint, **unless a board env reached only through `$KBCARD_BOARD_ENV` declares it**: that board is outside what the check consults (the second bound below), so it is named in the `✗` itself and is the one thing to check before deleting;
> - **a readable token file no board resolves, holding a different token ⇒ ⚠ and rc 0** — a second live credential, reported and not gated, because a store whose kanban token belongs to the framework's own tooling while every board here declares its own is a supported install; the `⚠` offers that reading as its third arm, so "nothing needs doing" is one of the answers it names rather than one you have to supply;
> - **a source it cannot read ⇒ ⚠ and rc 0**, naming the file: a `~/.kanban-*-board.env`, `~/.kanban-host.env`, the credential store, or a token file one of them names. A folder in place of such a file counts as one it cannot read, and so does a file whose own folder may not be searched. Which tokens this seat uses is then unknown, so the check reports neither `ok` nor a second credential; the same token in two files is still a ✗;
> - **several boards each with their own token, all in use ⇒ reported as `ok`, never as a finding.** Per-board isolation is the topology this section recommends, and the check does not report it as duplication. (Under `--quiet`, which is how `board-snapshot` runs it at SessionStart, an `ok` prints nothing at all — a `⚠` or a `✗` still does.)
>
> It names **sources and paths only** — never a token value, and never a digest. `board-snapshot` runs it at SessionStart, so a duplicate surfaces there.
>
> **Two bounds, stated because a check's edge is not guessable from its output.** A token file that **no source declares** and that the glob does **not** match — a `~/.kanban-dev-token.bak`, a copy under another directory — is outside the population and is not reported. And "no board resolves it" means every board env under **`~/.kanban-*-board.env`**: a board env parked elsewhere and reached only through `$KBCARD_BOARD_ENV` (see below) is outside what the check consults, and a token only that board resolves reads here as a second credential — or, if the seat also holds a copy of it, as an undeclared duplicate. **Both arms carry that bound in their own text**, the `✗` included, because the `✗` is the one that names a file to delete.

> **The default board (no `--board` flag)** reads `~/.kanban-dev-board.env`, and takes its token from whatever that file (or the host env) declares. On a box whose primary board is **not** named `dev`, you have three ways to work flag-free — pick one:
> - name that board `dev` (env at `~/.kanban-dev-board.env`), **or**
> - **set `KBCARD_BOARD_ENV`** to your primary board's env file — e.g. `echo 'export KBCARD_BOARD_ENV="$HOME/.kanban-<name>-board.env"' >> ~/.profile` (recommended on a single-board box), **or**
> - always pass `--board <name>`.
>
> Without one of these, a command such as `kbcard list` on a non-`dev` box exits `2` with `board env file not readable: …/.kanban-dev-board.env` — the error names these fixes and lists the `~/.kanban-*-board.env` files it did find, so a fresh box on a non-`dev` board isn't left reverse-engineering the default.
>
> **`next-dl` always needs a project, and that project's own board file comes before `KBCARD_BOARD_ENV`.** It reads the board file of the project you name: `~/.kanban-dev-board.env` for `kanban` and `--board kanban`, `~/.kanban-bridge-board.env` for `bridge`, `~/.kanban-<name>-board.env` for `--board` with any other name. `--board board`, `--board kanban-board` and `--board agent-bridge` use the dev, dev and bridge file when they have no file of their own. If the file is there but you cannot read it, `next-dl` reports it and does not use another board's file. It can then still give a number, from the decision logs on your machine only; `--require-counter` refuses that. Only when there is no such file does it use the file in `KBCARD_BOARD_ENV`, and it then says so on stderr.

## 3c. Seat identity for the owner claim (agent seats)

The card-start hooks claim a card after they move it to In Progress: they assign it to the seat's own kanban user. What they read, and every case in which they assign nothing, is [README § The card owner](../README.md#the-card-owner--the-kanban-assignee). A coord-installed seat already carries `COORD_AGENT`, and `COORD_CONFIG` too when its config is not at the default path. **A seat that claims cards under its OWN kanban user needs that user's id in its roster entry, for each kanban instance it works on:** `roster[].kanban_user_id`, an object keyed by the kanban host. The toolkit reads the field for every roster row whatever its role. The one id that must NOT go there is a user several seats share, such as a shared writeback or impl account: it would credit every card that user holds to the seat. A seat with no account of its own has no id to record and records no owner. (An impl seat that reaches the board only through the bridge does not use this toolkit's claim: it claims with the bridge's `board_take_card`, which reads the seat's bridge `identity.kanban_user_id`; keep that equal to the roster id, which `bridge:check` verifies.) Coord 0.61.0 or later writes the field for pm and solo seats (`hooks/bin/roster-kanban-uid.sh`; 0.58.0 has no writer); for any other seat that has its own account, set it by hand. This toolkit only reads it. Until a seat's entry carries it, the hooks still move cards and log that no owner was assigned, naming the missing field — so a seat with no id records no owner, where it used to get a tag.

To check a seat, run this from the environment the hooks run in. It loads the host env, whose API base gives the instance key, and calls the resolver the hooks themselves use, so it prints the user they would assign or the reason they would give for assigning nothing:

```bash
bash -c '. ~/.local/bin/_kb-board-lib.sh && kb_load_host_env && if kb_owner_resolve; then echo "seat $KB_OWNER_SEAT → kanban user $KB_OWNER_USER_ID on $KB_OWNER_HOST"; else echo "NOT RESOLVED: $KB_OWNER_WHY"; fi'
```

It prints either the mapping, such as `seat builder → kanban user 7 on kanban.example.com`, or the refusal, such as ``NOT RESOLVED: the roster entry 'builder' in the coord config (…) has no `kanban_user_id` object, …``.

## 4. Per-repo release config (only for repos that cut releases)

`promote-released-cards`, `release-pr-body` and `release-artifacts-check` read `<repo>/.release-pr.json`:

```bash
cp ~/agent-board-toolkit/examples/release-pr.json.example <your-repo>/.release-pr.json
# edit: set promote.{board_id, released_stage_id, source}, ref_token_regex (e.g. "DL-[0-9]+"),
# card_token_regex (e.g. "card#[0-9]+"), version_file/version_regex, dev/main branch names,
# and the artifacts set.
# promote.api_base: LEAVE IT A PLACEHOLDER and name the real host in $KANBAN_API_BASE
# instead — the box below says why, and what happens if you commit a real one.
# promote.source: REQUIRED, no default. "<owner>/<repo>" if the board tracks SEVERAL repos,
# or "*" to DECLARE that it tracks exactly one — see the box below. promote-released-cards
# REFUSES to run until this key is present.
# main_branch/dev_branch (optional, defaults "main"/"dev"): the branch the release
# baseline tag is resolved from, and the branch whose commits are bundled — omit both
# if your repo already uses those names.
# tag_format (REQUIRED, no default): how a version maps to its git tag — "v{{version}}" for
# v-prefixed tags (v1.2.3), "{{version}}" for unprefixed tags, or e.g. "release-{{version}}".
# It names the tag in every tool that acts on one: release-pr-body's body header and baseline
# (only tags the format can produce count as release tags, so a `deploy/…` tag is never the
# baseline), the tag release-tag-check (§6d) waits for, and promote-released-cards' derived
# --base — release-pr-body is the single place the answers are computed (`--tag`,
# `--last-release-tag`), so the tools cannot disagree. A config that leaves it out, or sets it
# empty, is REFUSED (rc 2) by each of those; only the modes that need no tag name run without
# it (release-pr-body --tool-version / --classify-commits, a manifest query with an explicit
# --base, and promote-released-cards with --base or --dls/--cards).
# ⚠ SET IT TOGETHER WITH YOUR TAGGING WORKFLOW. The key tells these tools what to EXPECT; it
# does not change what your tagging workflow CREATES, and nothing in the toolkit constrains
# that workflow. If the two disagree, §6d's gate waits for a tag nobody creates and refuses
# every release (it names the mismatch as a candidate cause, but it cannot fix it).
# Version extraction
# keeps exactly what YOUR version_regex matches, so a .NET Major.Minor.Build.Revision
# version needs a 4-segment version_regex: measured, a 3-segment one reads 1.22.1.0 as
# 1.22.1 and the release then tags and reports the truncated version, silently.
# version_extract_cmd (optional): a repo-relative path to an executable whose STDOUT is the
# version. Set it when your version lives INSIDE a code file — see the box below.
# line_obligation + lines (optional; only read by promote-released-cards --require-complete):
# for a repo that ships several product lines. "line_obligation": "bin/line-obligation" names
# YOUR program answering which lines a card owes (repo-relative; absolute or `..` is refused);
# "lines": [{"integration": "registry/dev", "release": "registry/main"}] declares each line
# beyond dev_branch. The gate then refuses a card while a line it owes lacks a `Lands: card-N`
# commit trailer in that line's release branch. Absent line_obligation = nothing changes. The
# oracle's contract is in bin/card-completeness's header, § CLAUSE (c); see the completeness box.
# changelog (optional object): the CHANGELOG gate's per-repo keys — exempt_paths, announce_paths,
# announce_exempt_branches, release_body_limit_bytes, path. Every key is optional; §6e.
jq . <your-repo>/.release-pr.json   # must parse (no trailing commas); remove the "_comment" line if you like
# A mistake in the file stops the release tools at rc 2 with a message: text that is not one JSON object,
# a value of another type than shown here in a key the tool reads, or a token pattern grep -E cannot use.
```

> **`version_extract_cmd` — set it when `version_regex` has to match CONTEXT to find your version.** `release-pr-body` resolves the version as the **whole first `version_regex` match**, which is right for a bare `VERSION` file (the match *is* the version) and wrong for a version declared inside a code file, where the regex must carry surrounding text to be unambiguous. With `"version_file": "config/app.php"` and `"version_regex": "'version' => '[0-9.]+'"`, the match is the string `'version' => '0.43.0'`, which is not a version number, so every mode that resolves the version is refused at rc 2. A version, from any source, is one to five dot-separated numbers with an optional `-` or `+` suffix.
>
> Point the key at the extractor **your repo already has**, rather than adding a capture group: a repo whose version needs context almost always owns a script for it already, because its tagging workflow needed one first — and then "what version is this repo at" has **two implementations**, which is the actual defect. `"version_extract_cmd": "bin/extract-version.sh"` makes the release body and the tag agree **by construction**. Its stdout **is** the version, taken verbatim; empty output, more than one line, or a non-zero exit is a refusal (rc 2) — never a silent fall-back to `version_regex`, which is the answer this key exists to override. `--version X.Y.Z` still beats it and runs nothing.
>
> ⛔ **It runs a command named by a config file — know the boundary.** The value is an **argv[0], not a command line**: it is exec'd **with no shell**, so arguments, `>`, `|`, `;` and `$(…)` are not interpreted (a value carrying them names no file and is refused); it must be **inside the repo** (an absolute path or a `..` component is refused); a value with no `/` is run as `./<value>`, never resolved through `$PATH`; and it must exist and be executable. What is trusted is the repo: the config and the script are both committed, and this tool is run by a releaser in a checkout of the code they are about to ship, where anyone who can edit either can already edit `bin/`. **That argument does not extend to CI over an untrusted head, so the key stops here:** `release-artifacts-check` (§6c) does **not** read it and must not — its classification compares the version at **two refs** (`git show <ref>:<file>`), which a command running in one checkout cannot answer, and executing a script the PR under review names would hand that PR code execution inside the job judging it. **Keep `version_file`/`version_regex` set** even when you set this key: they are what the §6c gate classifies by. A regex that matches its context works there: the gate compares the whole match at the two refs to see whether the version changed, and takes the number inside it as the version that the artifacts must carry. A release whose match holds no version number, more than one, or one with other text attached (`1.2.3rc1`) is refused at rc 2. A `v` in front is not part of the number, so `v1.2.3` is version `1.2.3`, and an `artifacts` path for the file `sbom/v1.2.3.json` is `sbom/v{{version}}.json`.

> **`ref_token_regex` and `card_token_regex` are TWO ID SPACES, not two spellings of one.** They are independent — set whichever your commit subjects actually use (set both if they use both) — but ⚠ **they are no longer optional for a repo that declares a `promote` block.** `release-artifacts-check` (§6c) refuses such a config unless both are declared, or the missing one is named in a `unset_correlation_keys` array; a repo with no `promote` block owes neither key. See the `unset_correlation_keys` box below for why the acknowledgement exists.
> - **`ref_token_regex`** (e.g. `"DL-[0-9]+"`) — the token's numeric part is a **decision-log number**, correlated against a card's `payload.dl_number`.
> - **`card_token_regex`** (e.g. `"card#[0-9]+"`) — the token's numeric part is a **card id**, correlated against the card's own `id`.
>
> **Do not migrate by re-spelling `ref_token_regex`.** If your subjects moved from `DL-NNN` to `card#NNNN`, add the second key — do not change the first. `promote-released-cards` reads `ref_token_regex` too and matches on `dl_number`, so a `card#` spelling there makes a range naming `card#42` correlate with whichever card carries `DL-42`: it **moves that card and reports `0 no-card`**. Leaving `ref_token_regex` unset (or on its old spelling) with no matching tokens in range is harmless — the manifest footer is simply omitted.
>
> **What each key buys.** `release-pr-body` reports card coverage on **stderr** — `release-pr-body: card coverage:` lines, never a body section — by dry-running `promote-released-cards` over the range's refs and naming any that have **no tracking card** — so a typo'd id, or a card belonging to a different board, is caught at release-prep rather than by a red post-merge promote run. (On a **repo-qualified** board that report carries **two** kinds, with opposite remedies — see the `promote.source` box in §4.) **It runs only when every one of its preconditions holds, and without any one of them the run prints no coverage line at all.** The set is stated once, in the `CARD COVERAGE PRECONDITIONS` block above `card_coverage_report()` in `bin/release-pr-body` — read it there rather than from a copy. ⚠ **The block ships only in a copy vendored from the toolkit release that carries card#10039, or later** — an older copy does not have it at all, and the precondition sentence it *does* carry is the falsified one that release corrects, so reading it as authority is worse than not reading it. That includes a copy redistributed by another project, whose lag behind this repo nothing in this tree can measure: run `grep -c 'CARD COVERAGE PRECONDITIONS' <your copy of release-pr-body>` before you trust one — **`0` means your copy predates this and you must upgrade it rather than read it.** A coverage line's presence IS the claim that coverage was measured, **or a named reason it could not be** — it never prints a placeholder saying it was not, because a report whose only content is "not checked here" says nothing about the release — one was struck by hand from a release PR body, and a hand-removal does not hold, since the next release re-emits it. ⚠ **The obligation therefore belongs in YOUR release doc:** state in your `VERSIONING.md` (or equivalent release flow) that `promote-released-cards --dry-run` is run over the release range **before merging**. A run with no coverage line means the check did not run — not that it passed. Each key also adds a machine-readable footer: `<!-- release-manifest:shipped-refs=DL-1,DL-2 -->` and `<!-- release-manifest:shipped-cards=5877,5874 -->` (bare ids — there is no token spelling for a consumer to parse).
>
> **`unset_correlation_keys` — declaring a correlation key intentionally absent.** `promote.source`, `ref_token_regex` and `card_token_regex` are what a release correlates on. A missing `promote.source` is loud (`promote-released-cards` refuses at rc 2), but the two token keys fail **silently**. With `card_token_regex` absent, `release-pr-body` emits **no** `shipped-cards` footer at **rc 0**, and when `ref_token_regex` still matches something no correlation-gap line fires and the card-coverage report can read *"All shipped refs have a tracking card"* — a clean line about coverage the range's card ids never received. That shipped on the consumer repos card#8423 enumerates before anyone noticed — that card owns the list, and no count is restated here. So `release-artifacts-check` (§6c) now refuses a config that declares a `promote` block and omits one of the three, and the one way through is to say so **by name**:
>
> ```json
> "unset_correlation_keys": ["card_token_regex"]
> ```
>
> The run then prints a `UNSET: card_token_regex` line naming the tool that goes quiet, and exits 0. Same two rules as `retired_artifacts`: a key that is **both** declared and listed is a config error (rc 2), so an acknowledgement cannot be planted over a live key; and a name that is not one of the three is a config error too — a misspelling acknowledges nothing, and would otherwise read as if it had. **A repo with no `promote` block is outside this entirely** and owes none of the three keys: the `promote` block is the claim that your releases move cards, and this check holds you to what that claim needs.
>
> A key that is present but **empty or whitespace-only** is refused as well (it is byte-identical to omitting it), and a token regex that `grep -E` cannot compile is refused with it. `release-pr-body` refuses such a pattern too, at rc 2, in every mode that reads the settings file, and so does `promote-released-cards` for `ref_token_regex`; for those two tools an empty value is the same as no value.
>
> **`--dls` takes decision numbers in the form of `ref_token_regex`.** `promote-released-cards --dls "DL-123,DL-124"` refuses the run at rc 2, before it sends anything, when an item is in another form, such as `124`, or when a number is left over in an item, such as `DL-123/124`. A pattern anchored with `^` or `$` needs one item per line. `--dls none` says that no decision number shipped.
>
> **Card ids are never derived from commit subjects by the mover.** `promote-released-cards` accepts them only via the explicit `--cards "5877,5874"` flag, because a descriptive `card#NNNN` mention in a subject ("supersedes card#1234") would otherwise relocate an unrelated card — with a DL token that misfire needs a matching `dl_number` stamp as well, but an id *is* the match. `release-pr-body` does derive them from subjects, and passes them with `--dry-run`.

> **`artifacts` is a must-move-together SET, not a memo.** Each entry is `<path> <prose>` — the path is the **leading whitespace-delimited token**, so **a member path may not contain whitespace**; everything after the first space is prose. `{{version}}` is expanded, and a single-level `{a,b}` brace set is allowed in the path (`sboms/v{{version}}.{spdx,cdx}.json` ⇒ two members). `release-pr-body` renders the set as the release PR's `- [ ]` checklist; `release-artifacts-check` (§6c) **asserts** it. Three member shapes, distinguished by the prose you write — and the shape a member was judged by is **printed on its OK line**, so check it says what you intended:
> - `docs/CHANGELOG.md → [{{version}}] section` — the literal text `[{{version}}] section` (matched case-insensitively) requires a **line beginning `## [<version>]`** in the file at head. This is the only **strong** shape. The trigger is that exact wording: `[{{version}}] entry` or `… heading` is **not** recognized and silently falls through to the weak shape below — which is why the OK line names the shape it used (`via '## [X.Y.Z]' heading line` vs `via content mention`).
> - a path whose **filename carries the version** (`sboms/v{{version}}.json`) — existence at head is the whole assertion.
> - anything else (`CLAUDE.md § Recent releases row`) — the file's content at head must **contain the version string. This test is UNANCHORED**: with version `0.25.0`, a file containing only `10.25.0` (or `0.25.01`) satisfies it. It is the catch-all for members whose agreement has no structure to key on, so it is deliberately weak — a member that needs a real assertion should use the `[{{version}}] section` shape.
>
> Every member must additionally appear in the PR's own changes and still exist at head **as a regular file** — a deletion appears in a diff, so the existence leg is what catches it, and a member that is a symlink, a directory or a submodule entry at head is refused by name rather than read (each of those answers a content read with something — a target path, a tree listing, a commit log — that can carry the version while asserting nothing about a release artifact). Declare only what a release genuinely must move: an over-declared entry fails every release PR, and an under-declared one is invisible — no tool can assert a member you never named.

> **The declared set is read from the FORK POINT as well as head, and head may only WIDEN it.** `.release-pr.json` is editable by the very PR the gate is judging, so a head-only read let a PR narrow the verdict it was judged by: delete an entry while still updating the file it named and every leg passed, rc 0, with no trace anywhere — and from the next release the fork point no longer carried the entry either. `release-artifacts-check` therefore compares the set declared at `merge-base(base, head)` against head's:
> - **added entries, and added brace alternatives, are free** — a widening is the normal case and changes nothing (the comparison is on *expanded members* with `{{version}}` held as a placeholder, so reordering a brace set is a no-op and adding an alternative is not a removal).
> - **`version_file` / `version_regex` are read from the fork point only.** A head edit to either is *ignored*, not refused — so retargeting them can no longer make a real release PR classify as "version unchanged", and a legitimate change to them still costs nothing.
> - **a member declared at the fork point and absent from head fails in its own right** (rc 1), whether or not that member's own checks would have passed, and **on every PR class** — a release PR *and* an ordinary one. The removal and its acknowledgement are wanted in the same PR.
>
> **`retired_artifacts` is how a legitimate retirement gets through** — an optional array beside `artifacts`, in the same entry format, read at **head** (it is the PR's own declaration; a fork-point read would make retirement impossible). Move the entry across and the run prints a `RETIRED: <entry>` line and exits 0 instead of refusing. The failure message prints the exact line to paste. Two rules: a member listed in **both** arrays is a config error (rc 2), so a tombstone cannot be planted against a member that is still declared; and once the retirement has passed through one release the entry is inert — the fork point no longer carries the member, so nothing consults it. Retiring is deliberately a *declaration*, not a silence: the diff shows a key named `retired_artifacts` changing, and the CI log names what stopped being asserted.
>
> **A repo whose fork point has no usable config is warned, never refused.** Config absent (the adoption PR that creates it — all three real adoptions created it *inside* a release PR), unparseable, or missing the classification keys: the run prints a `::warning::` naming the fallback, classifies with head's keys, and compares against an empty baseline — i.e. exactly the pre-fork-point behaviour. Refusing would be an rc no PR could fix, since those keys can only reach the fork point through a merged release. **The same rule holds per ENTRY.** A malformed entry (no leading path token — an empty string included — an empty brace set, or the reserved comparison token written literally) is `rc 2` when head declares it, because the PR that wrote it can fix it; read from the **fork point** it gets a `::warning::` naming the entry and is dropped from the baseline, its siblings still compared. Refusing there would be unfixable in the same way: the only repair for a malformed entry is to delete it, and the PR carrying that deletion would be redded by the entry it is deleting.

> **`promote.source` is REQUIRED and has no default — declare your board's ARITY.** `dl_number` and `pr_number` are **repo-scoped** counters: repo A's PR #15 and repo B's PR #15 are different pull requests carrying the same number. On a board that tracks one repo that is harmless for a DL (a PR number is not — see *The PR leg* below); on a board that tracks several it is a collision, and `promote-released-cards` — which writes cards into a **terminal** stage — then promotes **another repo's** cards. Measured by a reporting peer on a board carrying three repos: one release's **15 shipped PRs matched 24 cards across all three**, including cards already released from a different repo's own version line.
>
> There is no safe default, for the same reason `KANBAN_EXPECTED_HOST` has none: a vendored tool cannot assume your topology, and the unsafe assumption here is a **write**. So the key is required and the tool refuses — naming this fix — until it is set.
>
> - **`"source": "<owner>/<repo>"`** — the repo this release ships (e.g. `"acme/widget"`). Every **DL**-matched card is qualified against it using the card's own by-ref source, derived exactly as the kanban server derives it: `payload.repo` (when it is a string containing `/`), else the first of `payload.pr_url`, `payload.issue_url`, `payload.html_url`, `external_link` that is a GitHub URL with a trailing `/pull/`, `/issues/`, `/commit/`, `/tree/` or `/blob/` segment. A card belonging to a different repo is **not promoted and is named**; so is a card with **no derivable source** — stamp it (`kbcard patch --pr-url https://github.com/<owner>/<repo>/pull/<N>`) and re-run, or promote it by hand. Neither is an error: both are pre-existing board conditions, reported on stderr and counted in the summary, and neither changes the exit code. Both also go to `$GITHUB_STEP_SUMMARY` under Actions, since a stderr line in a green job is invisible in a collapsed log. <!-- by-ref-source-rule: HOME — the operator-facing full statement. `tests/by-ref-source-claim-selftest.sh` holds the field order in the sentence above against the shipped `derive_source`, and refuses a copy of this rule anywhere in the tree that drops the `payload.repo` condition. -->
>
> <!-- by-ref-source-rule: POINTER --> ⚠ **Clearing or re-pointing a URL does NOT move the source of a card that carries a `payload.repo`.** The precedence above is not a tie-break that a later write can flip: `payload.repo`, when it is a string containing `/`, is the answer outright. So `kbcard patch --clear pr-url` on such a card cannot detach it from its repo, and `--pr-url` pointed at another repo cannot re-attribute it — on a card WITHOUT `payload.repo`, both do exactly that. Check which case you are in (`kbcard show --task <id>`) before acting on either. (This is attribution only. Which pull request a card counts for on promote's PR side is read from its `pr_url` alone — *The PR leg* below — so there, re-pointing the URL does decide it.)
>
>   **What release prep shows.** `release-pr-body`'s card-coverage report (stderr) gives the two cases on **separate lines, with opposite remedies** — read it as such:
>
>   - **⚠ Shipped refs with no tracking card:** no card of *this repo* carries the ref. That includes a ref whose only match was **another repo's** card (the promote log's `⊘` line names it). Remedy: **create or correct** a board card.
>   - **⚠ Shipped refs whose card carries no by-ref source:** the card **already exists** and carries the ref — it is missing only the repo-qualified source. Remedy: **stamp the card that is there**, `kbcard patch --pr-url …`. **Do not create a second card**, which is what this line exists to stop you doing.
> - **`"source": "*"`** — an explicit **declaration** that the board tracks exactly ONE repo, so a bare `dl_number` is unambiguous on it. `*` is a declaration, **not** a wildcard match: use it only when the board really is single-repo.
> - ⚠ **The PR leg is `(repo, number)` under BOTH declarations.** A PR number is a per-repo counter, and a repo moved to a new GitHub org restarts at #1 while its board is re-mapped to the new repo — the board stays single-repo and `"*"` stays true, yet the old repo's #15 and the new repo's #15 are two pull requests on it. So a card counts as tracking a shipped PR only when its **`payload.pr_url`** names that pull request of the repo being released — `.promote.source`, or under `"*"` **`$GITHUB_REPOSITORY`** (which a promote runner sets). A bare `pr_number`, the `.../pull/0` placeholder beside one, and a `payload.repo` / `issue_url` / `external_link` beside one are **named and skipped** (`pr-unqualified` on the summary line), never promoted; a `pr_url` naming another repo's pull request is `other-repo`; and a card whose shipped `pr_number` its own `pr_url` contradicts (the URL names a number this release did not ship) is named and skipped as `pr-diverged` — the URL is what the card tracks. Stamp a skipped card with `kbcard patch --task <id> --pr <N> --pr-url <its pull request URL>` and re-run, or promote it by hand. A card **already in the released stage** is never named or counted by any of these checks — no promotion was on the table for it. Under `"*"` with `$GITHUB_REPOSITORY` unset or empty (a run off a runner) there is no repo to compare against, so a run whose release ships a pull request is **refused at rc 2 before any board read** — pass `--source <owner/repo>` or set `GITHUB_REPOSITORY=<owner>/<repo>`; an explicit `--dls` / `--cards` run ships no pull request and is not refused. The DL leg and `--cards` are unchanged.
>   - ⚠ **Two conditions this rests on that neither end can verify.** The tool can compare the repo a card's `pr_url` names; it cannot know which repo a number in the release came from, or whether two repo names are one repository.
>     - **The release range ships the released repo's own pull requests.** A commit's number is the pull request whose merge commit the released repo's GitHub says it is, never a `(#N)` in its subject. On the **first release after a move to a fresh-history repo** that kept its git history, the range (last old-repo tag..head) still holds old-repo squash commits, which are no pull request of the new repo: their cards are not matched. The run names each such commit whose subject ends `(#N)` (that is the OLD repo's number) and counts them as `commits-uncredited` on its summary line. Promote those cards by hand, by id — `promote-released-cards --cards <id>[,<id>…]` (an explicit id is exempt from repo qualification).
>     - **A GitHub *transfer* keeps numbers.** A transferred repo's #N is the same pull request, and the old URL still resolves — but the tool compares the repo the URL *names*, so `oldorg/<repo>/pull/N` is refused `other-repo` by a `neworg/<repo>` release. Re-stamp those cards to the new owner (`kbcard patch --task <id> --pr-url https://github.com/<new-owner>/<repo>/pull/<N>`) or promote them by `--cards`. ⚠ That re-stamp is right **only** after a transfer; after a fresh-history move it is exactly the collision this leg refuses.
> - **`--source "<owner>/<repo>"|"*"`** overrides the key for one run (a dry-run pointed at another repo). An explicitly empty `--source ""` is a config error, so an unexpanded shell variable can never fall through to whatever the committed config says.
>
> The value must be a bare `<owner>/<repo>`: a URL, a `.git` suffix, a glob like `owner/*`, a bare name, extra path segments or embedded whitespace are all refused by name — each is a spelling that would look configured while correlating to nothing. Case is folded (`ACME/Widget` and `acme/widget` are the same board arity), matching how the server stores a card's source. **`--cards` is exempt**, deliberately: a card *id* is not a repo-scoped counter, so an explicitly named id is promoted regardless of its source — and the run says so on stderr rather than doing it silently.
>
> ⚠ **Adopting this on an existing install is a one-line edit, and until you make it every promote run fails at rc 2.** Add the key to the `promote` block; single-repo boards want `"*"`. `release-pr-body`'s card-coverage report degrades gracefully in the meantime — it reports that the coverage check could not run rather than failing the body.
>
> ⚠ **And the value must be the repo it is declared in.** A resolved source other than `"*"` is compared against **`$GITHUB_REPOSITORY`** — case-folded on both sides — and a mismatch refuses at rc 2 **before any board read**. Nothing else could catch a typo'd or copy-pasted slug: it passes every shape check above and then correlates against no card at all, so every release promotes **0** and exits **0**. The leg does **not** fire when `$GITHUB_REPOSITORY` is unset (an operator's terminal, a vendored cron — there is no repo identity to check against there) and does not fire on `"*"` (a declaration, not a repo name). It applies to `--source` too: the flag overrides the *value*, and a run promoting another repo's cards is the failure, not the channel that asked for it. A **fork** running your release workflow is refused by the same leg, on its own `$GITHUB_REPOSITORY`.

> **The mover asks GitHub, so the job needs a token.** Every run that derives its refs from the git range (neither `--dls` nor `--cards`) asks which pull request each commit of the range is, and needs `$GITHUB_TOKEN`/`$GH_TOKEN` with **`pull-requests: read`** on the released repo. Without it, or when GitHub does not answer, the run stops at rc 2 and promotes nothing. A commit is pull request #N only when it is #N's merge commit. The mover reads non-merge commits only, so by `pr_number` it finds a **squash-merged** pull request; one merged with a **merge commit** is found by a DL token, or by `--cards`. A **cherry-picked copy** of a merged PR, or any commit of a **rebase merge** but the last, is no pull request, so a card tracked only by `pr_number` is not promoted from it: pass it with `--cards`. A commit like that whose subject still ends `(#N)` is named on stderr and counted as `commits-uncredited` on the summary line, unless #N's own merge is in the range too; one whose subject carries no number cannot be told from a direct push and is not. A card named by a DL token in the subject is still found.
>
> **A pull request from a fork gives no card.** Its author writes the title, so a decision number in it, or a card's `pr_url` that names it, would let an outsider choose which card moves. This holds for a squash merge, a merge commit and a rebase merge, and also when GitHub no longer names the head repository because it was deleted. The run names each such pull request on one line and counts it as `fork-prs-withheld`, and its exit code is the one the rest of the release gives. If it finished a card, move that card by hand or run `promote-released-cards --cards <id>`. `--dls` and `--cards` are not affected. The release body and its manifests still list a fork's work.
>
> **The private fork of a security advisory gives no card either.** GitHub lists no pull request for it, so the run knows its commits by the merge: what a merge titled exactly `Merge commit from fork` brought in, and a commit of that title where the repository squashes. Each such commit has its own line, which names the merge too, and each such merge counts as one in `fork-prs-withheld`. A rebase leaves no such sign: when the advisory itself, or the release pull request that holds its merge, is merged by rebase, those commits count as yours.
>
> **A fork can hold back a card of yours, but not move one.** In each case below the run names the commit or the pull request, and `--cards <id>` is the remedy:
> - **A commit that is no pull request's merge commit** (a direct push, or a commit that came in with a merge commit or a rebase merge) counts as the fork's when a merged pull request from a fork lists it too, or when it is on the second side of a merge titled `Merge commit from fork`.
> - **Your own work in an advisory's private fork** counts as the fork's, unless a pull request of yours made the commit.
> - **In a shallow clone, a commit that GitHub names no pull request for** is `NOT MEASURED`, your own direct pushes included, because the advisory's merge can be outside the clone. Check out with `fetch-depth: 0`.
> - **A fork's commit that says `This reverts commit <sha>`** makes a claim, not a fact. The commit it names, and what that commit reverted, are `NOT MEASURED` and counted as `commits-unmeasured`.
> - **A decision number after the quoted title of a `Revert "…"` or `Reapply "…"` subject** is not read, because in a title that was cut it can be a fork author's text. The commit is counted as `commits-unmeasured`; its own pull request still counts.
>
> ⚠ A copy of a fork's commit that you push or merge yourself, such as a cherry-pick or a backport, is your commit, and its subject is read. Take out a decision number that is not yours.

> **The COMPLETENESS GATE — `--require-complete`, opt-in, and turning it ON is YOUR decision.** A card's `pr_number` holds ONE pull request, so a card whose work spans several reaches its shipped stage when whichever part merged FIRST merged — and this mover, which selects by that stage and writes into a TERMINAL one, then records the whole card as released while the rest is open or unreleased. With the flag, each matched card is put to `bin/card-completeness` (vendored beside the mover; `--completeness PATH` if you keep it elsewhere) and is REFUSED, by name, while a pull request whose HEAD BRANCH carries its token is still OPEN or was MERGED into your integration branch (`.dev_branch`, default `dev`) by a commit this release does not contain — and refused the same way when those pull requests cannot be READ, because a silence is not an answer. A pull request from a fork, or whose head repository was deleted, does not hold a card back, whatever its branch is called; one line names it. The run then exits **5** with every refusal named; the cards that ARE complete still move. Absent, nothing about the run changes.
>
> **Several product lines? Declare the LINE OBLIGATION too.** Without it the gate measures one integration branch and one release head, so a card fixed on `dev`/`main` is promoted while your second line (`registry/dev`, say) never received the fix. With `"line_obligation"` and `"lines"` in `.release-pr.json` (the config block above), each matched card is also asked of your oracle — which lines does `card-<N>` owe? — and refused while one of those lines' release branch (`refs/remotes/origin/<release>`; the primary line's is the release head) has no commit whose `Lands:` trailer names the card. It reads local history, so the checkout needs `fetch-depth: 0` (a shallow clone refuses every card) and the other lines' release branches fetched, which `fetch-depth: 0` does. The gate's `ON` line names the oracle and every line it measured. `bin/card-completeness`'s header § CLAUSE (c) owns the oracle's contract and what counts as a landing.
>
> **A `Lands:` trailer from a fork does not count.** Its author writes the commit message, so it could make a card look landed on a line where the work is missing. For the cards it is asked about, the gate asks GitHub which pull request each commit with such a trailer came in with. A commit from a fork's merged pull request (squash, merge commit or rebase), or from one whose head repository was deleted, is passed over, and one line names the commit and the pull request. GitHub lists no pull request for the private fork of a security advisory, so the gate knows those commits by the merge: what a merge titled exactly `Merge commit from fork` brought in is passed over too, the merge included, and so is a commit of that title where the repository squashes; the line names the merge. A rebase would leave no such sign. Any other commit without a pull request counts as yours: a landing that you cherry-pick and push straight to a second line counts as before. If a fork did land the work, repeat the trailer in a commit of your own on that line. **Your own work in an advisory's private fork needs that too.** When GitHub does not answer, the card is `UNMEASURED` and is not promoted. Two things to know:
> - A copy of a fork's commit that you push or merge yourself is your commit. Take out a `Lands:` trailer that is not yours.
> - `card-completeness --owed-lines` has no API and no credential, so it still counts a fork's trailer. Do not move a card because of its rows.
>
> **What it costs you to switch on, before you do:** the oracle reads GitHub, so the job needs `$GITHUB_TOKEN`/`$GH_TOKEN` with **`pull-requests: read`** and `contents: read`; a release whose PRs the token cannot see refuses EVERY card rather than promoting one; a stale open PR nobody intends to land holds its card back until that PR is closed; and correlation is by CARD TOKEN on the head branch, so a repo whose branches name only a DL gets no protection from it. `bin/card-completeness`'s header owns the predicate and the full list of what it cannot see — read it there, and read a green run as "no unreleased PR NAMED this card", never as "this card is finished".
>
> ⚠ **`0 completeness-refused` at rc 0 is ALSO what a gate asked about the wrong population looks like, so the gate's `ON` line names that population: the resolved RELEASE HEAD and the INTEGRATION BRANCH, each with the channel it came from.** Both resolve from two channels and neither wrong resolution has any other symptom. With no `--head` the release head is whatever the checkout is at — run from an integration-branch checkout the window is empty and the gate has nothing to find. The integration branch is `.dev_branch` in the PR-editable `.release-pr.json`, which is **not** one of the correlation keys `release-artifacts-check` guards, so a PR pointing it at the release branch empties the window permanently. This is the same rule the `api_base` resolution above follows, applied to the gate.

> **`.release-pr.json` is security-sensitive.** `.promote.api_base` is the host the release-CI writeback token (`KANBAN_WRITEBACK_TOKEN`) is sent to. A PR that edits `api_base` to an attacker host would exfiltrate the token on the next promote run. `promote-released-cards` (and `board-card-start`) reject any `api_base` that is not `https://` on the **expected host** before sending the token. **`KANBAN_EXPECTED_HOST` is REQUIRED — there is no baked default** (the toolkit ships onto your own kanban host, so it assumes none). Set **`KANBAN_EXPECTED_HOST`** in the promote-CI env (a repo/org variable — out-of-band from this PR-editable file) to your kanban host; the guard accepts that host or a subdomain of it. Leaving it unset makes the guard **fail closed** — the token is never sent. Review any `api_base` change as a credential-scope change.

> **You are meant to leave `api_base` as a placeholder, and name the real host in `$KANBAN_API_BASE` instead.** The real kanban host does not belong in a repo — least of all one that is vendored — so committing it is the thing to avoid, not the thing to do. `promote-released-cards` reads **`$KANBAN_API_BASE`** in preference to `.promote.api_base`; unset or empty means "use the committed value". **Both sources meet the same host guard**, so an env-supplied base that is not `https://` on `$KANBAN_EXPECTED_HOST` refuses exactly as a committed one does — the override moves the *target* out of the repo, it does not exempt it from the *constraint*. With the target and the constraint both supplied out-of-band, a PR editing `.release-pr.json` can move **neither**. Every run states, on stderr, **which of the two channels** the base it is about to use came from — the one thing a two-source resolution can get wrong that nothing else in the output reveals. It deliberately does not echo the base itself, since a legitimate api_base may carry userinfo; a **refusal** does echo it, because you cannot fix a value you cannot see — with any **userinfo masked to `***`**, so the host you need is on the line and the credential is not (a base with no userinfo is printed verbatim, exactly as before).
>
> **Running it by hand** (the release-prep dry run `release-pr-body`'s card-coverage report also performs — and which needs all three variables, since a config carrying only the placeholder refuses before the first request):
>
> ```bash
> export KANBAN_API_BASE="https://kanban.example.com/api/v3"   # your host — NOT committed anywhere
> export KANBAN_EXPECTED_HOST="kanban.example.com"             # or from ~/.kanban-host.env (§3)
> export KANBAN_WRITEBACK_TOKEN="$(cat ~/.kanban-<board>-token)"
> promote-released-cards --dry-run            # -> `api_base resolved from $KANBAN_API_BASE, host-guarded against '…'` then the summary
> ```
>
> `--dry-run` moves nothing; drop it only when you mean to promote. A run that refuses with `api_base '…' is not https:// on '…'` names, in the same line, which channel the offending value came from — fix that one.
>
> ⚠ **A red promote step is not always a failed one, and the exit ladder is published by the tool rather than here (card#9938).** Every move is reported from a re-read of the card, so a run can end `NOT APPLIED` (the board was read and disagrees with the write) or `UNVERIFIED` (the write went out and this run could not read what it did) as well as applied or refused. **Run `promote-released-cards --help` and read § EXIT CODES for what each rc means and — the half a gate actually needs — what each is CONDITIONAL on.** That block is where the ladder is STATED; every other surface in this project — this page and `README.md` included — points at it instead of carrying a copy. It ships inside the vendored script, so it cannot drift from the code the way `README.md`'s copy did: round 2 of card#9938 changed the ladder and left that page publishing the pre-change rule for a whole round. ⛔ **Before you build a gate on the rc, read it** — not every failed move reaches a non-zero exit, and the summary line's `<n> failed.` tail is the check for the one that does not. The previous behaviour reported every `2xx` as a move and exited `0`, which is how a release once read as fully promoted with all 28 of its cards still in Shipped.

## 5. Verify (expected output shown)

```bash
kbcard list --column backlog            # -> JSON array of cards (or [] if empty) on STDOUT, plus ONE line on
                                        #    stderr: `kbcard: list --column backlog: <M> of <N> board cards
                                        #    matched`. That line is the filter's denominator, not an error —
                                        #    every filtered read prints it; an unfiltered one prints none. A
                                        #    non-empty, well-formed result proves token + board IDs + API base
                                        #    are all correct.
kbcard show --task <some-id> | jq .id   # -> the task id echoed back
```
Using the card-start hooks? Check them too — `board-hooks-check <repo-dir>…` reports each hook **LIVE**, **NOT-LIVE** or **UNMEASURED** (exit `0` / `1` / `4`), with the git hooks' wiring and arming as separate facts; installing the git hooks does not arm them, and the dispatch hook is registered by hand ([`HOOKS.md` § Is each hook live on this seat?](HOOKS.md#is-each-hook-live-on-this-seat--board-hooks-check)).

If `kbcard` errors with `HTTP 401` → token wrong/missing. `token file not readable: …` → the path in `KBCARD_TOKEN_FILE` is missing, may not be read, or names a folder instead of the token file. `column '...' is not defined` → a `KB_STAGE_*` id is unset in your env file: `--column <name>` resolves `KB_STAGE_<NAME>` (any name the env declares — `kbcard stages` lists them), so add the variable for the column you asked for. A curl/connection error → `KBCARD_API` host wrong. `board env file not readable: …/.kanban-dev-board.env` → this box has no default (`dev`) board — set `KBCARD_BOARD_ENV` or pass `--board <name>` (see §3b); the error lists the boards that do exist.

## 6. (Optional) Consume a tool from a product repo's CI

A repo whose CI runs a toolkit tool (e.g. `release-promote-cards.yml` runs `bin/promote-released-cards`) can't use `~/.local/bin`. Two consumption paths:

### 6a. GitHub Actions consumer — the composite action (preferred)

Consume `promote-released-cards` via the [`promote/`](../promote/action.yml) composite action, SHA-pinned. Drift is impossible (nothing is copied), presence is guaranteed, and dependabot's `github-actions` ecosystem tracks the pin and PRs version bumps — no manual re-vendor ritual.

```yaml
# in the promote job, which must grant `permissions: { contents: read, pull-requests: read }` — the
# script asks GitHub which pull request each shipped commit is, and refuses at rc 2 without it (§4) —
# after checking out the CONSUMER repo with
# fetch-depth: 0 + fetch-tags: true (the script derives the shipped-ref
# range from the consumer's git history; it fail-closes on a shallow clone):
- uses: <owner>/agent-board-toolkit/promote@<full-40-char-SHA>  # vX.Y.Z
  with:
    writeback-token: ${{ secrets.KANBAN_WRITEBACK_TOKEN }}
    expected-host: ${{ vars.KANBAN_EXPECTED_HOST }}
    api-base: ${{ vars.KANBAN_API_BASE }}   # the real api base, passed to the script as $KANBAN_API_BASE; use it when the committed value is a placeholder (it normally is). Still host-validated against expected-host
    dls: ${{ github.event.inputs.dls }}         # optional workflow_dispatch passthrough
    shipped-stage-ids: '52'                    # optional, EXAMPLE id — use YOUR board's Shipped-class stage id(s), comma-separated. A matched card NOT in one is skipped, so a stale/recycled DL stamp on a declined card is never promoted. Blank = no guard (prior behavior). Prefer a LITERAL — see below
    # require-complete: 'true'                # optional COMPLETENESS GATE — see the box in §4. REFUSES a card whose other PRs are still open or unreleased. Absent = off, byte-identical
    dry-run: ${{ github.event.inputs.dry_run }} # optional workflow_dispatch passthrough — ⚠ declare that dispatch input as `type: boolean`, NOT a free-text string (see the box below)
    # source: 'acme/widget'                    # optional OVERRIDE of the REQUIRED .promote.source (§4). Normally leave it out and set the key in .release-pr.json — the script refuses before any read if neither is present. Same literal-not-a-variable reasoning as shipped-stage-ids below, and stronger: a blank input here does NOT disable a guard, it falls back to the committed key
```

#### The writeback token's identity

`KANBAN_WRITEBACK_TOKEN` moves cards on the board, so it should be able to do that and little else. Set it up once per agent seat:

1. **A dedicated kanban user named `<seat>-release`**, where `<seat>` is the seat's roster id (for example `builder-release`). One user per seat, shared by every repo that seat releases. Do not reuse a person's account or the seat's own working account.
2. **Give it a Custom board role with only "Move tasks" enabled on each board it promotes on, and no membership on any other board.** Its only write is a column move, so that is the one grantable permission it needs. In the board's members page pick the **Custom** role and leave **Move tasks** as the only ticked box (the Custom role starts with Create tasks and Modify tasks ticked too; untick them). Through the API it is role `board_custom` with `custom_permissions` `{"move": true}` and every other key (`create`, `update`, `delete`, `comment_delete_any`, `attachment_delete`, `webhook_manage`) `false`. The mover reads the board (`GET tasks/search.json`), moves each card (`PATCH tasks/<id>.json` carrying only `workflow_stage_id`, which the kanban app authorizes on `task.move` alone) and reads it back (`GET tasks/<id>.json`), plus the one read below; every board role can make those reads. Not Admin, not the owner: a token's abilities only distinguish verbs (`read` for GET, `write` for POST/PATCH/PUT/DELETE), so the token cannot narrow anything its user's **board role** allows. An Admin can also add and remove members, create webhooks (each sends the board's events to the public URL it names), change workflows and custom fields, delete any card, and reset the DL counter; the owner holds all of that and can also archive or delete the board. **Member (`board_member`) also works**, but it adds creating and editing cards, which the mover never does. A Custom role keeps a set of permissions no checkbox removes (archive cards, manage subtasks, comment, upload attachments, track time); a Member holds those too. Granting the Custom role any of `delete`, `comment_delete_any`, `attachment_delete` or `webhook_manage` gives it part of an Admin's reach, and the mover warns on it.
3. **Issue the token with the `read+write` scope, not `*` (Full access).** `read+write` passes both verb checks; `*` also passes any ability the kanban app adds later.
4. **Keep the secret where pull-request workflows cannot read it.**
   - **Public repos:** put the secret in a GitHub **environment** named `kanban-writeback` whose deployment branches are **`main` only** (repo Settings → Environments: create `kanban-writeback`, limit its deployment branches to `main` alone, add `KANBAN_WRITEBACK_TOKEN` as an environment secret there, then delete the repository secret of that name). Declare the environment on the promote job:

     ```yaml
     jobs:
       promote:
         runs-on: ubuntu-latest
         environment: kanban-writeback   # the secret exists only for jobs running on main
         steps:
           # … checkout, then the action above, unchanged:
           - uses: <owner>/agent-board-toolkit/promote@<full-40-char-SHA>  # vX.Y.Z
             with:
               writeback-token: ${{ secrets.KANBAN_WRITEBACK_TOKEN }}
     ```
   - **Private repos on a GitHub plan without environments:** there is nowhere to fence the secret. A repository secret is readable by every workflow run in the repo, including one a same-repo pull request edits. The board role in step 2 is then the whole limit on what a leaked token can do.

**The mover checks the token's permissions on every run that sends a request.** That read is the first request of the run, made before the board read and before the "no shipped refs — nothing to do" exit, so a dry run with nothing to promote (`--dls none --dry-run`) makes it too. Only a run the tool refuses before sending anything (a config, source, token or host refusal, or a range it cannot derive) skips it. `promote-released-cards` reads the token's own user (`GET users/current.json`), which lists each of the user's boards with its `owner_id` and the user's effective `permissions` there. If the user owns the target board, holds any permission a Member does not, or the read fails or does not list the board, it prints a `⚠ WARNING` naming the ownership or the extra permissions to stderr and to the job's step summary. The warning does not change the exit code or what is promoted. `promote-released-cards --help` (the `KANBAN_WRITEBACK_TOKEN` block) owns the exact rule.

Pin by **full 40-char SHA with the `# vX.Y.Z` comment** (the comment is what dependabot parses). The consumer repo still needs its own `.release-pr.json` (§4) — **including `promote.source`, which is REQUIRED and has no default: without it every run of this action fails at rc 2, naming the key and the fix** — and unset-guards for the two repo variables if it wants friendlier errors than the script's own fail-closed ones.

> **The BOOLEAN inputs take `true` or `false`, lower-case, and REFUSE anything else at rc 2.** `require-complete` and `dry-run` are the two. An empty value — the input left out, or a `${{ }}` expression that resolves to nothing because the run was not a `workflow_dispatch` — still means `false`, so the passthrough above is safe on a push-triggered run. Everything else (`True`, `TRUE`, `yes`, `on`, `1`, and their negatives) is a refusal naming the input, **not** a value read as `false`: a composite action's inputs are strings, the test that consumed them was `[ "$X" = "true" ]`, and a near-miss spelling therefore produced a run byte-identical to one where the input was never passed — for `dry-run` that meant **real board writes for an operator who asked for a preview**, with nothing in the log to say so. ⚠ **If you wire `dry-run` to a `workflow_dispatch` input, declare that input `type: boolean`** — a `type: string` (or `type: choice` with `True` among its options) hands this action whatever the operator typed.
>
> **Give `shipped-stage-ids` a literal, not a bare `${{ vars.… }}`.** The stage ids are per-board
> constants that change only when the board's columns are reconfigured, so a repo variable buys
> nothing — and it fails **silently** in the one direction that matters. An unset variable renders
> as a blank input, the action correctly omits the flag, and the source-stage guard is simply
> **off**: no error, no warning, and a promote summary identical to a run that never asked for the
> guard. The workflow file still *reads* as guard-enabled, so the next person to audit it sees a
> protection that isn't running. That is the same "looks enabled, isn't" shape the guard exists to
> prevent, one layer up.
>
> If you do source it from a variable, **preflight it** exactly like `KANBAN_API_BASE` and
> `KANBAN_EXPECTED_HOST` above — an explicit `::error::` on empty, so an unset variable fails the
> job instead of quietly downgrading it:
>
> ```yaml
> - name: Preflight the source-stage guard
>   env:
>     KANBAN_SHIPPED_STAGE_IDS: ${{ vars.KANBAN_SHIPPED_STAGE_IDS }}
>   run: |
>     if [ -z "$KANBAN_SHIPPED_STAGE_IDS" ]; then
>       echo "::error::vars.KANBAN_SHIPPED_STAGE_IDS is unset — this workflow reads as guard-enabled but the source-stage guard would run OFF. Set it, or pass a literal." >&2
>       exit 1
>     fi
> ```
>
> Note this is a *consumer-side* choice: the action cannot tell "the operator omitted the input" from
> "the operator wired a variable that is unset", so it cannot warn on blank without crying wolf at
> every consumer who has deliberately not adopted the guard. Only the consumer knows its own intent.

### 6b. Non-Actions consumer — vendor + drift-check

For CI that can't `uses:` a GitHub action (or a project that prefers one literal copy — e.g. PM-project vendors per the Task-tracking standard §8 amendment — see [`ADOPTION.md`](../ADOPTION.md)), vendor the script **into the repo** and record the version, then let CI guard drift:

```bash
mkdir -p <repo>/bin
cp ~/agent-board-toolkit/bin/promote-released-cards <repo>/bin/promote-released-cards
cp ~/agent-board-toolkit/bin/release-pr-body <repo>/bin/release-pr-body
# release-pr-body is REQUIRED beside the mover whenever it derives the shipped refs from the git
# range (no --dls/--cards): it asks `release-pr-body --classify-commits` which commits ship, and
# refuses at rc 2 without it (card#11602). Re-vendor the two TOGETHER — an older release-pr-body
# refuses the flag, and the mover then refuses too. It asks GitHub, so the CI step that runs the
# mover needs `curl` and GITHUB_TOKEN set to a token with `pull-requests: read` (§4).
# …and bin/card-completeness beside it IF you run the mover with --require-complete (§4's
# completeness box). Without the flag the mover never looks for it; with the flag and no oracle
# beside it, every matched card is refused as UNMEASURED rather than promoted.
cat ~/agent-board-toolkit/VERSION > <repo>/.agent-board-toolkit-version    # record what you vendored
# add a CI step (or pre-commit) that fails on drift:
~/agent-board-toolkit/bin/agent-board-toolkit-drift-check ~/agent-board-toolkit <repo>   # -> "drift-check: OK"
```

**Exit status of the drift-check.** `0` is in sync, `1` is drift, a missing library or a version difference. `2` is no verdict: a bad invocation, or a file or folder that could not be read (each is named on an `ERROR` line, a missing toolkit `VERSION` included). Drift found beside an unreadable file is `1`.

**Also copy `LICENSE`** — `cp ~/agent-board-toolkit/LICENSE <repo>/bin/LICENSE.agent-board-toolkit` (never over your own repo's LICENSE) — it carries the licensor's `Required Notice:` line, which the license requires you to pass on with any copy you distribute; or skip the copy and keep that line and the license URL in your own repo's NOTICE instead. Either satisfies the license's own requirement (the terms or their URL, plus the notice) — carrying `LICENSE` just does both in one file. `agent-board-toolkit-drift-check` skips any `bin/` file with no same-named counterpart in the toolkit, so this copy is invisible to it.

**A vendored copy can say what it is, without a checkout beside it:** `<repo>/bin/<tool> --tool-version` prints the toolkit release the file was stamped at, from the file alone. Which tools answer it is derived, not listed: `tests/tool-version-stamp-selftest.sh` holds every member to the flag, and its header (THE POPULATION IS DERIVED, THE REACH OF STEP 2) is the one statement of that set and of what it cannot see. It is not the same as what the sibling recipe below tells you to copy (for `adopt-to-dl` it lists `kbcard`, which does not answer the flag). For a tool the selftest's population holds, a copy that refuses the flag as `unknown arg` is older than the flag, never a version; for any other tool the refusal says nothing about its age. The drift-check above compares against a checkout; this is the question you can still ask when there is none.

> **Vendoring a *lib-sourcing* bin (not `promote-released-cards`)?** The interactive/hook bins `source` `bin/_kb-board-lib.sh` as a sibling, so you must copy **the lib too** into the same `bin/` (`cp ~/agent-board-toolkit/bin/_kb-board-lib.sh <repo>/bin/`). **Which bins those are is derived, not listed** — `grep -lE '^[[:space:]]*source "\$KB_LIB"' ~/agent-board-toolkit/bin/*` answers it for the version you are vendoring, which a list written here cannot (the list this replaced was already wrong for the newest bin in the tree). Without the lib the tool refuses at startup — since v0.11.2 that is a self-naming message pointing back at this section, **not** the bare `source: …/_kb-board-lib.sh: No such file` it used to be — and it refuses on **every** invocation, `--help` included, because the lib is loaded before any argument is read. `board-card-start` is the one deliberate variant: it runs from a git hook that must never block a checkout, so it reports that board automation was skipped and still exits 0. `agent-board-toolkit-drift-check` also flags a lib-sourcing bin vendored without the co-located lib. The release bins need no lib — but two of them need each OTHER, which is the same failure one directory over: `release-tag-check` resolves its release classification and its tag name by exec'ing siblings in the `bin/` it was copied into, and `changelog-gate` its release classification, and each refuses by name (rc 2) when one is not there. **Which siblings a bin needs is derived, not listed** — and the derivation is on the PROPERTY (*this file resolves its own directory, and then names something else in it*), never on the variable a given bin happens to spell that directory into. Run this against the version you are vendoring:
>
> ```bash
> cd ~/agent-board-toolkit/bin
> for f in *; do
>   [ -f "$f" ] || continue                       # a stray bin/__pycache__/ is a directory, not a bin
>   grep -qE 'dirname.*(\$0|BASH_SOURCE|__file__)' "$f" || continue
>   sibs="$(grep -v '^[[:space:]]*#' "$f" | grep -oE '[A-Za-z0-9_][A-Za-z0-9._-]+' | sort -u \
>           | grep -Fxf <(ls) | grep -Fxv "$f" | tr '\n' ' ')"
>   printf '%s needs: %s\n' "$f" "${sibs:-(nothing)}"
> done
> ```
>
> The first `grep` is the property; the second half intersects the file's own non-comment text with the **actual contents of `bin/`**, so what comes back is always a set of files you can copy. An earlier recipe here matched two variable NAMES (`$SELF_DIR`, `$d`) instead, and a name-matching pattern answers about the NAME, not the property: re-run against this tree it returned exactly the two bins that use those two spellings, a documentation filename as a spurious third, and a `grep: bin/__pycache__: Is a directory` — while `adopt-to-dl` (`next-dl`, `kbcard`), `dependabot-deploy-reconcile` (`_dependabot-reconcile.py`) and `board-session-close` (`install-board-hooks`, its advisory-leg helpers) resolve their own directory under other spellings and appeared nowhere. **Weakest properties, so this is not over-cited** — the first is the only SILENT one, and the rest all err toward over-collection: **a file whose text does not match the property `grep` produces no line at all**, so a bin that resolves its own directory some other way is absent from the output rather than reported as unexamined, and you cannot tell that from a clean run. Invert the first `grep` to list what it skipped, and read those — on this tree none of them resolves its own directory another way, but that is a fact about today's `bin/`, not about the recipe. Then: it over-collects a sibling merely *named* in a message or help string (err toward one file too many — copying a bin you did not need costs nothing); it cannot see a sibling whose filename is assembled at run time from pieces; and it answers only about files in `bin/`, so a bin needing a sibling **directory** — `install-board-hooks` needs `hooks/` — comes back as `(nothing)` and is not this recipe's question. Vendor them together, and re-vendor them together: a new bin beside an old sibling gets the old sibling's answer. §6a/§6c/§6d/§6e consumers have nothing to do here — an action carries the whole `bin/`.
>
> **Vendoring `kbcard`?** It is made of several files: `kbcard` itself and the `bin/_kbc-*.sh` files, which it loads from the directory its own resolved path is in, like the shared lib. It also reads `bin/_card-text-rules.json` there, the card-text rules (README.md § Plain-language card text), and `kbcard archive` runs `bin/_kbc-may-archive.py`, which needs `bin/_kbc-archive-lib.py`. The recipe above lists them on the lines of `kbcard` and of its `_kbc-*` files. Copy them together and re-vendor them together: `cp ~/agent-board-toolkit/bin/{kbcard,_kb-board-lib.sh,_card-text-rules.json,_kbc-may-archive.py,_kbc-archive-lib.py} ~/agent-board-toolkit/bin/_kbc-*.sh <repo>/bin/`. Without one of the `_kbc-*.sh` files every `kbcard` call, `--help` included, stops at rc 1 with a message that names it; without the rule file, every `kbcard` check that needs the rules refuses at rc 2 with nothing sent. `agent-board-toolkit-drift-check` compares the copies you have, but it does not report a missing one.

> **Vendoring `board-session-close`, or any of the `bin/_kbc-*.py` helpers?** There is a SECOND sibling lib on the same terms, in Python: `bin/_kbc-archive-lib.py`, which the helpers path-load beside themselves. **Which helpers those are is derived, not listed** — `grep -l '_kbc-archive-lib.py' ~/agent-board-toolkit/bin/*.py` answers it for the version you are vendoring. **Re-vendor `bin/_kbc-archive-lib.py` TOGETHER with any helper you copied**, exactly as the bash lib above: shared code moves INTO that lib over time (`stage_field_maps` and `live_cards` did), so a new helper beside an old lib fails at runtime with `AttributeError: module '…' has no attribute 'stage_field_maps'` — and it fails at the call site, mid-report, not at startup. `board-session-close` resolves its advisory legs as siblings of itself with no env override, so a copy vendored **without** them still runs and says which leg did not run (advisory — a missing leg never blocks a close), but it cannot report what that leg reports.

**Both paths** require **`KANBAN_EXPECTED_HOST`** — §6a supplies it via the `expected-host` **input** (step-level env overrides job env, so setting it only as job env does NOT reach the action's script; pin it as a repo variable and pass it through), §6b sets it in the CI job's env (alongside `KANBAN_WRITEBACK_TOKEN`). It pins the host `promote-released-cards` will send the token to, out-of-band from the PR-editable `.release-pr.json` (see §4). **This is required, not optional:** with no baked default, an unset `KANBAN_EXPECTED_HOST` makes the promote step fail closed (exit non-zero, token never sent). See [`UPGRADE.md`](UPGRADE.md) for keeping a vendored copy (§6b) current; action consumers (§6a) upgrade via the pin. **Both paths** also want the token set up as §6a's *The writeback token's identity* says — the user, its role, the token scope and the `kanban-writeback` environment apply to a vendored copy exactly as to the action.

### 6c. GitHub Actions consumer — the release-artifact gate

Consume `release-artifacts-check` via the [`release-artifacts/`](../release-artifacts/action.yml) composite action, SHA-pinned on the same terms as §6a. It asserts every member of your `.release-pr.json` `artifacts` set (§4) actually moved in a release PR:

```yaml
name: Release artifacts
on:
  pull_request:
    # `edited` fires on a base RETARGET, and the verdict is a function of the base
    types: [opened, edited, reopened, synchronize]
permissions:
  contents: read
jobs:
  release-artifacts:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full-40-char-SHA>  # vX.Y.Z
        with:
          fetch-depth: 0     # REQUIRED — see "What the check reads" in agent-board-toolkit docs/INSTALL.md §6c
      - uses: <owner>/agent-board-toolkit/release-artifacts@<full-40-char-SHA>  # vX.Y.Z
        with:
          base-sha: ${{ github.event.pull_request.base.sha }}
          head-sha: ${{ github.event.pull_request.head.sha }}
          # config: .release-pr.json   # optional; the default
```

**Why `edited` is in `types:`, and where else you owe it.** The default `pull_request` event set (`opened`, `synchronize`, `reopened`) does not fire when a PR *field* is edited after opening, so a gate whose verdict is a function of such a field keeps answering about the pre-edit value — here the **base**, which a retarget changes. The obligation generalises to any workflow of yours that reads `github.event.pull_request.*` (a title-reading gate has it for the title) — including one on `pull_request_target`, which fires on the same activity types and populates the same object. The toolkit holds that rule over **its own** `.github/workflows/` in CI; a recipe pasted into your repository is outside that reach and is yours to keep.

**What the check reads.** It resolves the merge base of `base-sha` and `head-sha`, reads **the config itself at both ends** of that range (the fork point's copy is the declared set and the classification keys the PR is judged by — see §4), reads the version file at **both** ends, and reads each declared member's type and contents at **head** — all of it `git show`/`git ls-tree`/`git cat-file` against the local clone, none of which a shallow one can serve. That is what `fetch-depth: 0` is for. **This section owns that inventory**: the toolkit's own [`release-artifacts-gate.yml`](../.github/workflows/release-artifacts-gate.yml) points here rather than restating it.

**The config is read from COMMITS, never from the working tree.** On a `pull_request` event the checkout is the *merge* ref, so a tree read answers about a merge nobody wrote. Two consequences worth knowing before you adopt: a config that exists only in the checkout and is **not committed at head** is refused (rc 2) rather than used, and a config **committed at head but absent from the checkout** is fine. `--config` may name a path in a subdirectory; it is normalized to repository-root-relative once, and a `--config` whose directory is not inside **this** repository's checkout is refused by name — including one that resolves inside a *different* repository, where the normalized path would otherwise be re-rooted here and the run would answer about this repository's own config instead of the one named.

> **Lockstep — one sanctioned copy.** [`release-artifacts/action.yml`](../release-artifacts/action.yml)'s `description:` restates the read inventory above *and* the fail-closed rule below, because a SHA-pinned consumer reads the action itself and cannot follow a pointer into these docs. **Correcting either one here means correcting `release-artifacts/action.yml` in the same change.**

**The asserted range is `merge-base(base-sha, head-sha)..head-sha` — the PR's own changes — never base's tip.** That is a correctness requirement, not a refinement, because base-branch drift after the fork point corrupts both halves of the check:

- **the MOVED leg:** a hotfix landing on the base branch after the fork makes that file differ between base's tip and head, so it appears in a base-tip diff and *spuriously satisfies* "this artifact moved" for a member the PR never touched. Measured on a fixture: base-tip exits **0** with `all 5 declared artifact member(s) moved and agree`, merge-base exits **1** naming the member.
- **the CLASSIFICATION:** a version bump arriving on the base branch makes base's tip read the *same* version as head, so a real release PR is classified "version unchanged" and the entire gate silently does not run. Base-tip exits **0** with `not a release PR; nothing to assert` on a PR that is genuinely missing a member.

You still pass `base-sha` — it is what the fork point is resolved *from*.

**No `paths:` filter, deliberately.** The gate must observe every PR in order to *classify* it: a PR whose version **value** is unchanged between the fork point and head is not a release PR and asserts no member. That is not the same as costing nothing — the config is read at **both** ends and the fork-point comparison (§4) runs *before* the classification and independently of it, so an ordinary PR that drops a declared entry without acknowledging it is refused exactly as a release PR would be. Classifying by value rather than by "the version file appears in the diff" is what makes this correct for a repo whose `version_file` is a whole config file (kanban's is `config/app.php`), where the file-moved test would misfire on any unrelated edit.

**An equal value at both ends is not on its own a non-release, because the value is the FIRST `version_regex` match over content head owns.** Any line matching the regex above the version line — a `# was 0.1.0` comment, an older version string in a config array, a deliberately prepended line — makes both ends extract the same value, and a real release PR would read as "version unchanged" with every member leg silently not running, for the price of one line and no config edit. So on an equal classifying value the check compares the two ends' **sets** of matched values, which head cannot make equal while shipping a version the fork point does not carry:

- **exactly one value present at head and absent from the fork point** *names the version being shipped* — the PR is classified as a release of that version, behind a `::warning::` saying so, and every declared member is asserted against it;
- **more than one** is `rc 2`: which version is being shipped is genuinely unknown, and reading that as "not a release PR" would be a silent non-run;
- **none** is the ordinary unchanged verdict. A value the fork point carries and head *drops* is a deletion, not a release, and does not enter the test.

> **Cost, stated so you can price it before adopting.** A `version_regex` that matches more than the version declaration puts an ordinary PR in reach of the first rule: add a version-shaped string to the version file on a non-release PR and it is classified as a release of that value, so the declared members are asserted and the check reds. The remedy is the regex — tighten it to the declaration (kanban's `'version' => '[0-9.]+'` shape, not a bare `[0-9.]+`; a regex that matches text around the version also needs `version_extract_cmd`, §4) — and it must land in **its own PR**, because `version_regex` is read from the fork point and takes effect only once merged.

**It also guards the CORRELATION keys, and this is the one leg that is not about `artifacts`.** A config declaring a `promote` block must declare `promote.source`, `ref_token_regex` and `card_token_regex`, or name the missing one in `unset_correlation_keys` (§4). Read at **head only** — there is no narrowing to catch, since deleting a key is what this reds on, and a fork-point read would red every consumer's next PR for a key their already-merged config never had. It runs **before** the empty-`artifacts` opt-out (the two are independent declarations: a repo that opted out of the artifact legs still promotes) and is **skipped under `--classify-only`**, whose caller (`release-tag-check`, post-merge on a push) cannot act on a config finding — the PR run is where it can be fixed, and every repo that runs the mode runs the full check on its PRs. It does **not** re-implement `promote.source`'s accept set: `promote-released-cards` owns that predicate, a malformed value is already a loud rc 2 there, and a third copy of a predicate that has already diverged once in service would buy a shift-left at the price of a false red the day the copies disagree.

> ⚠ **Price this before you bump the pin: the pin does not travel with the config.** On a `pull_request` event GitHub takes the **workflow** — hence the `uses:` SHA — from the **base-merged** ref, while the recipe above hands the action `pull_request.head.sha`. So the first time you bump this action's pin on your integration branch, **every branch you already have open that was cut before the correlation keys landed reds on a config it never touched.** It is not a config bug at that head and it must not be fixed as one: declaring the key again on a feature branch lands a duplicate declaration, and `unset_correlation_keys` there tombstones a key that is live on the base. **Merge the base branch** — and the author does not have to work that out: the refusal reads the key's state at the branch's fork point and at the base tip, and prints the one remedy those two facts select, together with the facts themselves. Branches that already carry the keys, and the release PR shape itself, are unaffected.

**It fails closed** (rc 2) on an unresolvable merge base, an unreadable version file, a config not committed at head, a member declared in both `artifacts` and `retired_artifacts`, a `promote`-declaring config missing (or mis-typing) an unacknowledged correlation key, or a version file that carries several values head introduced while its classifying match is unchanged — naming which end of the range it is and the path, rather than reading any of them as "not a release PR", which would be a silent non-run of the entire gate. A shallow checkout is the usual cause of the first two, hence `fetch-depth: 0`.

**What it deliberately does not close.** Stated so an adopter knows the shape of the guarantee rather than inferring a stronger one:

1. **A prose edit that downgrades a member's assertion strength** (`[{{version}}] section` → `… entry`) still passes, at the weaker arm. The closing mechanism exists — prefer the fork point's prose — and is declined because attacker-weakening and a legitimate change of changelog format are the *same observable*, and since the fork point is the previous release the corrected prose could never land. The OK line **names the arm**, so a downgrade is legible in the CI log.
2. **Renaming the config *and* retargeting the workflow's `config:` input in one PR** takes the no-usable-fork-point-config path, behind a single `::warning::` — or any PR whose merge base predates the config, which takes the same path. Bounded by the workflow file being head-editable, which no config-level design can close.
3. **A rename with no workflow edit** is rc 2 — only the paired change goes green.
4. **`retired_artifacts` and `unset_correlation_keys` are head-editable narrowing surfaces by construction.** Each is declared, logged and one line; neither is impossible. Both are deliberately *declarations* rather than silences — the diff shows a named key changing and the CI log names what stopped being asserted — which is the whole difference from the state before them, where the narrowing left no trace anywhere. **Deleting the whole `.promote` block is a WIDER narrowing than either of them**, and it is the one that leaves no `UNSET:` line at all: the correlation leg is triggered by that block, so removing it removes the obligation rather than acknowledging it. It is self-limiting rather than guarded — `promote-released-cards` reads `.promote.board_id` / `.released_stage_id` and dies rc 2 without them (measured), so the post-merge promote job reds on the next release — but the red arrives one merge later than this gate would have, and it names the missing board keys, not the narrowing.
5. **A version file whose *whole matched value set* head can make equal to the fork point's.** The set comparison above closes the prepended-line shape, and the remaining reach is narrow: head must ship a version the fork point already carries somewhere in that file. What is *not* closed is the regex itself — a `version_regex` matching more than the version declaration is a config the repo owns, and this check can only report on the values that regex selects.
6. **An under-declared `artifacts` array is invisible.** No tool can assert a member you never named.
7. **A correlation key that is present, well-formed and WRONG.** This check asserts that the three keys are there, are non-empty strings, and (for the two regexes) compile — not that they match what your subjects carry, and not that `promote.source` names your repo. The first is reported by `release-pr-body`'s correlation-gap lines on stderr over each release range; the second is refused by `promote-released-cards` against `$GITHUB_REPOSITORY` (§4). Neither is answerable here: this check sees one config, not a range and not a runner.

### 6d. GitHub Actions consumer — the untagged-release gate

Consume `release-tag-check` via the [`release-tag-check/`](../release-tag-check/action.yml) composite action, SHA-pinned on the same terms as §6a. It goes in the workflow that **reports a release as shipped** — the promote job, a deploy, a notification — and refuses to let that report happen while the release's tag does not exist:

```yaml
name: Promote released cards on merge to main
on:
  push:
    branches: [main]
permissions:
  contents: read          # sufficient — the gate polls refs with `git ls-remote` and writes nothing
jobs:
  promote:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full-40-char-SHA>  # vX.Y.Z
        with:
          fetch-depth: 0     # REQUIRED — the release classification reads both ends of the range
          fetch-tags: true   # for the §6a promote step below — NOT for this gate, which polls
                             # the REMOTE (the tag is created after this checkout is taken, so
                             # no local ref set can carry it)

      - name: Refuse to promote an untagged release
        if: github.event_name == 'push'   # a workflow_dispatch run has no github.event.before
        timeout-minutes: 10               # a BACKSTOP, sized above the tool's own bound — see below
        uses: <owner>/agent-board-toolkit/release-tag-check@<full-40-char-SHA>  # vX.Y.Z
        with:
          before-sha: ${{ github.event.before }}
          after-sha: ${{ github.sha }}
          # config: .release-pr.json   # optional; the default
          # remote / timeout / interval / read-timeout — optional; blank = the tool's own
          # defaults, which are where those numbers are argued. Leave them blank unless you
          # have a reason, and state the reason where you set them.

      - uses: <owner>/agent-board-toolkit/promote@<full-40-char-SHA>  # vX.Y.Z
        with: { ... }        # §6a
```

**Order is the whole point.** The gate must run **before** the step that reports the release. A gate placed after it refuses a release that has already been reported — the board is already wrong, and the red run is now about a state you have to repair by hand.

**Why this exists at all, in one line:** a tagging workflow and a promoting workflow that share the `push: <main>` trigger with no `needs:` between them are **two independent runs**, so the promoting one wins the race on *every* release and reports "shipped" before the tag exists — and on the release where the tag never arrives at all, that report is simply false and stays false. (This repo's own v0.28.0: the tag push took a 403, promote reported success three seconds later, and the board asserted a shipped release for 17m27s until a human re-ran the job.) The tool therefore **waits** rather than refusing on sight; an immediate hard-refuse would red every release. `release-tag-check --help` owns the bound, why it is what it is, and what happens when it is reached — it is not restated here.

**Your `tag_format` is what names the tag it waits for** (§4). A repo on a non-`v` scheme (`{{version}}`, `release-{{version}}`, a date string) is asserted against the tag that scheme names — the same key `release-pr-body` resolves the tag from. A repo that leaves the key unset is refused at rc 2 with the key named: there is no default (card#12945), so a `v`-prefixed repo declares `"tag_format": "v{{version}}"`. ⚠ **The key and your tagging workflow must be set together:** `tag_format` tells this gate what to expect and does **not** change what your tagging workflow creates — the toolkit constrains that workflow in no way at all. A repo that sets the key without moving its tagger has a gate waiting for a tag nobody creates, which refuses **every** release at the bound; the refusal takes a second look and names the tag that IS at the commit as a candidate cause, but that is a diagnosis, not a repair.

**Size the `timeout-minutes` backstop above the tool's own worst-case runtime** — stated in [`bin/release-tag-check`](../bin/release-tag-check)'s header, and deliberately not restated here: it moved once when a second bounded read was added, and the copies of it did not. That ordering is the difference between a job that reports `failure` — a refused release — and one that reports `cancelled`, which is not a verdict about the tag at all. The tool bounds each individual poll so its own wait is what ends first; on a host with no coreutils `timeout` on `PATH` it says so on a `::warning::` and the polls are unbounded (GitHub-hosted runners ship coreutils).

**What a refusal is, and is not.** A red gate means *check whether the tag exists* — not *the board write failed*. Three refusals with three different messages: the tag is absent past the bound, the tag exists at a **different** commit (two merges claimed one version, or the release PR forgot to bump the version file — refused immediately, since waiting cannot change it), or the remote could not be **read** on the final poll, in which case the tag is **UNMEASURED, not absent** and the message asserts nothing about it. All three exit 1: a release that cannot be confirmed must not be reported as shipped.

The first of those takes a **second look before it names a cause**, without the tag-name filter, and says which of three worlds it measured: no tag of any name is at the commit (the release merged untagged — check your tagging workflow's run), *some other* tag is (the release IS tagged and this gate waited for a name your tagger does not create — check `tag_format` against that workflow, above), or that second look could not read the remote either, in which case the refusal says the **cause** is unmeasured rather than picking one. A refusal names its own cause or claims nothing; sending an operator to a workflow run that succeeded is the failure mode this replaces.

> ⚠ **The refusal is loud in Actions and silent on your board.** When the gate refuses, the cards simply stay where they were — there is no "release refused" signal on the board itself. Watch the workflow run, not the column.

> **Lockstep — one sanctioned copy.** [`release-tag-check/action.yml`](../release-tag-check/action.yml)'s `description:` restates the preconditions above (checkout depth, the `push`-only guard, the caller-owned backstop), because a SHA-pinned consumer reads the action itself and cannot follow a pointer into these docs. **Correcting either one here means correcting `release-tag-check/action.yml` in the same change.**

### 6e. GitHub Actions consumer — the CHANGELOG `[Unreleased]` gate

Consume `changelog-gate` via the [`changelog-gate/`](../changelog-gate/action.yml) composite action, SHA-pinned on the same terms as §6a. It asserts that every card shipped since your last `v*` tag owns a bullet in `docs/CHANGELOG.md`'s `[Unreleased]` region, so the release *collects* bullets instead of reconstructing them. [`bin/changelog-gate`](../bin/changelog-gate)'s `--help` header owns the rule — what obliges, what discharges, what each `changelog.*` key does and where it is read — and this section does not restate it.

```yaml
name: Changelog gate
on:
  push:
    branches: [main, dev]          # your release and integration branches
  pull_request:
    # `edited` fires on a TITLE edit, and the PR title is an obligation source
    types: [opened, edited, reopened, synchronize]
permissions:
  contents: read
jobs:
  changelog-gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full-40-char-SHA>  # vX.Y.Z
        with:
          fetch-depth: 0     # REQUIRED — full history, every tag and every branch; keep the default ref
      - uses: <owner>/agent-board-toolkit/changelog-gate@<full-40-char-SHA>  # vX.Y.Z
        with:
          base-sha: ${{ github.event.pull_request.base.sha }}
          head-sha: ${{ github.event.pull_request.head.sha }}
          pr-title: ${{ github.event.pull_request.title }}
          head-ref: ${{ github.event.pull_request.head.ref }}
          # config: .release-pr.json   # optional; the default
```

**On a `push` run the four PR inputs are empty** and the gate judges what landed, reading `changelog.*` at HEAD — that is intended, not a wiring fault. **Keep the checkout's default `ref:`:** on a pull request it is the merge commit, and the gate reads that merge to judge the PR's own tokens on the diff its squash will land. **`fetch-depth: 0` is required three ways:** the obligation set is every commit since the newest `v*` tag (a shallow clone is refused), the release classification reads both ends of the PR, and a release-classified PR reads `changelog.*` where it was cut from `refs/remotes/origin/<dev_branch>` — refused at rc 2, naming the ref, when that branch was not fetched.

**Configure it in `.release-pr.json`** (§4) with an optional `changelog` object; every key in it is optional, and `examples/release-pr.json.example` shows each one. The keys are `path`, `exempt_paths`, `announce_paths`, `announce_exempt_branches` and `release_body_limit_bytes`. A key the pinned version does not read is a `::warning::` naming it, never silently used. **`tag_format` other than `v{{version}}` is refused at rc 2** — this gate reads `v*` tags only. The two keys the gate *does not* take from config: the obligation grammar `card#[0-9]+` (a gate whose trigger a PR can edit can be switched off by that PR) and the bullet grammar.

**Your bullets.** The discharging line is a bullet whose **bold lead names the card**: `- **card#123** — …`, `- **card#123 / DL-0042** (#87) — …`, or `- ⚠ **BREAKING — … (card#123)** — …`. A card named only in the prose after the lead discharges nothing. Several distinct bullets for one card pass; **no duplicate shape is reported**.

**Vendoring instead (§6b)?** Vendor `bin/changelog-gate` together with `bin/release-artifacts-check`: the gate execs it from its own directory for the release classification, on every pull-request run, and refuses at rc 2 by name when it is missing. §6b's derivation recipe prints that dependency for the version you are vendoring. Run it as `changelog-gate --base <sha> --head <sha> --title <title> --head-ref <branch>` on a pull request, and with no arguments on a push.

### 6f. GitHub Actions consumer — the decision-log collision gate

Consume `dl-collision-gate` via the [`dl-collision-gate/`](../dl-collision-gate/action.yml) composite action, SHA-pinned on the same terms as §6a. It refuses a pull request whose decision log (`CLAUDE_DECISIONS.md` by default) uses one `## DL-NNN` number twice, mints a number already on the live tip of its target branch, adds a DL heading with no well-formed number, or ends inside an unclosed code fence. [`bin/_decision-log.py`](../bin/_decision-log.py)'s docstring owns the grammar, the predicate and its bound; [`bin/dl-collision-gate`](../bin/dl-collision-gate)'s `--help` header owns the steps. Neither is restated here.

```yaml
name: DL collision gate
on:
  pull_request:
    # NO `paths:` filter: one that stops matching makes this gate absent, not red.
    # `synchronize` re-reads the target tip — the only way the second of two concurrently
    # minted numbers is ever caught. `edited` is the only event a RETARGET fires: without it a
    # PR moved to another base keeps a verdict judged against the old target (§6c says why).
    # A title or body edit fires it too, which only re-runs a check that executes no code from
    # the PR and whose verdict neither field changes.
    types: [opened, edited, reopened, synchronize]
permissions:
  contents: read
jobs:
  dl-collision-gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full-40-char-SHA>  # vX.Y.Z
        with:
          fetch-depth: 0     # REQUIRED — and keep the default ref: the base snapshot is HEAD^1 of the PR merge
      - uses: <owner>/agent-board-toolkit/dl-collision-gate@<full-40-char-SHA>  # vX.Y.Z
        with:
          head-sha: ${{ github.event.pull_request.head.sha }}
          base-ref: ${{ github.event.pull_request.base.ref }}
          # log-path: CLAUDE_DECISIONS.md   # optional; the default
```

**Keep the checkout's default `ref:`.** On a pull request it is the `refs/pull/N/merge` commit, and the gate pairs the work tree with that merge's first parent (`bin/pr-base-snapshot`); a work tree that is not this PR's merge is refused at rc 2, never given a guessed base. **The bound people assume away:** two open PRs that each mint the same new number both pass, because neither number is on the target branch yet; the second reds on its first run after the first merges.

**Before you enable it — two states of the target branch's log refuse every pull request.** The gate judges each PR's merge, so a defect already on the target branch is in every PR's input:

- **The log ends inside an unclosed code fence.** Every PR is refused, including the one that closes it, because the gate reads the fence from the target branch, not from the PR. Close it before you enable the gate; once the gate runs, only a path it does not block can close it (a direct push, or a merge that bypasses the check).
- **The log already uses one DL number twice** — including through a heading indented 1–3 spaces, which renders as a heading and which the gate reads. Every PR is refused until a PR renumbers one of the two entries to a free number; that PR passes.

Check the target branch's log before you add the workflow, with the predicate the gate runs:

```bash
git fetch origin <target-branch>
git show origin/<target-branch>:CLAUDE_DECISIONS.md > /tmp/target-log.md
python3 ~/agent-board-toolkit/bin/_decision-log.py check --head /tmp/target-log.md; echo "rc=$?"
```

`rc=0` is clean. `rc=8` is the unclosed fence and `rc=5` the duplicate (each named on stderr): fix it first. `rc=7` is **not** a blocker, and is reached only once neither of those holds: run without `--base`/`--target`, the check refuses every placeholder heading (`## DL-TBD`), while the gate refuses only one a PR adds, so placeholders already on the target branch pass it. This list is the one statement of both preconditions.

**Exit status.** `1` is a refusal (a verdict about the log). `2` means the gate measured nothing — usage, no base snapshot, the log unreadable at base or target, the fetch failed, or the predicate exited with a status the gate does not enumerate. Both fail the step.

**Vendoring instead (§6b)?** Vendor `bin/dl-collision-gate`, `bin/pr-base-snapshot` and `bin/_decision-log.py` together: the gate runs both from its own directory and refuses at rc 2 by name when either is missing. Run it as `dl-collision-gate --head-sha <sha> --base-ref <branch> [--log PATH]` inside the PR merge checkout.

**Reading the grammar from another tool.** A consumer that must agree with the gate on what an entry is (an allocator's local-log veto, say) path-loads `bin/_decision-log.py` and calls `header_scan` / `header_numbers` — the module docstring declares that contract, and `tests/decision-log-selftest.sh` checks it. A shell tool runs `_decision-log.py floor <log>` instead, which prints the highest number one log holds, deliberately counting headings inside a code fence that the gate skips (`cmd_floor`'s docstring says why); `next-dl`'s offline `max+1` scan does. The grammar reads top-level ATX `## DL-` headings only; a setext H2 or a heading inside a blockquote or list item is not read (the grammar comment names these).

### 6g. GitHub Actions consumer — the shared-file check

Consume `pin-check` via the [`pin-check/`](../pin-check/action.yml) composite action, SHA-pinned on the same terms as §6a. It fails when a file that you share between repositories by copying no longer matches the checksum in the `PIN` file beside it. [`bin/pin-check`](../bin/pin-check)'s `--help` header owns the `PIN` format, the exit statuses and what the check does not catch: an out-of-date `PIN`, a change that edits a file and its checksum together, and a file that no `PIN` line names.

```yaml
name: Shared files
on:
  pull_request:
    # NO `paths:` filter: one that stops matching makes this check absent, not red.
    # `edited` is the only event that a change of the base branch fires.
    types: [opened, edited, reopened, synchronize]
permissions:
  contents: read
jobs:
  pin-check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<full-40-char-SHA>  # vX.Y.Z
      - uses: <owner>/agent-board-toolkit/pin-check@<full-40-char-SHA>  # vX.Y.Z
        with:
          pins: |
            .github/some-shared-tool/PIN
```

List every `PIN` by name. They are not searched for, so that deleting one fails the check. **To update a copied file,** copy the new version over it, then replace the `version` line and the file's `sha256` line (`sha256sum <file>` prints the digest) in the same change.

**Vendoring instead (§6b)?** Vendor `bin/pin-check` alone and run it as `bin/pin-check <PIN>...` from the repository root.

## Worked example (host install, primary board named `dev`)

```bash
git clone <agent-board-toolkit-remote-url> ~/agent-board-toolkit
# ...then run §2's PATH symlink loop against that clone. It is not repeated here: §2 is its one
# owner, and the two guards in it are the difference between installing your tools and planting a
# symlink cycle inside the clone above. Then:
hash -r
# §3 host config — BOTH lines, not just the api base: KANBAN_EXPECTED_HOST is what makes the
# resolved KBCARD_API a host this box recognises, and with it unset every host is unrecognised.
cp ~/agent-board-toolkit/examples/kanban-host.env.example ~/.kanban-host.env && chmod 600 ~/.kanban-host.env
# ...edit KBCARD_API and KANBAN_EXPECTED_HOST in ~/.kanban-host.env...
cp ~/agent-board-toolkit/examples/kanban-board.env.example ~/.kanban-dev-board.env && chmod 600 ~/.kanban-dev-board.env
# ...fill in IDs in ~/.kanban-dev-board.env...
printf '%s' 'TOKEN_HERE' > ~/.kanban-dev-token && chmod 600 ~/.kanban-dev-token
# ...and DECLARE it: there is no default token path, so this line is not optional.
echo 'export KBCARD_TOKEN_FILE="$HOME/.kanban-dev-token"' >> ~/.kanban-dev-board.env
kbcard list --column backlog        # -> [ {...}, ... ] on stdout, `… <M> of <N> board cards matched`
                                    #    on stderr (the filter's denominator)   ✓ install verified
```
