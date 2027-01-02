#!/usr/bin/env bash
# kbcard-parts-selftest.sh — kbcard is made of bin/kbcard and the bin/_kbc-*.sh files beside it. A copy
# without one of them stops before it does anything, with one message that names what is missing.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

PARTS=("$HERE"/../bin/_kbc-*.sh); PARTS=("${PARTS[@]##*/}")
COPY="$TMP/copy"
# copy_without <file>… — a fresh copy of kbcard and everything it sources, less the files named.
copy_without() { rm -rf "$COPY"; _cp_bin "$BIN" "$COPY"; for f in "$@"; do rm "$COPY/$f"; done; }
# run_copy <args…> — run it; sets rc, out and err.
run_copy() { rc=0; out="$("$COPY/kbcard" "$@" 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"; }

echo "== every file is loaded, and a complete copy works =="
eq "kbcard loads exactly the bin/_kbc-*.sh files there are" "$(printf '%s\n' "${PARTS[@]}" | LC_ALL=C sort)" \
   "$(sed -nE 's/^for KBC_PART in (.*); do$/\1/p' "$BIN" | tr ' ' '\n' | LC_ALL=C sort)"
copy_without
run_copy help
eq "control: a complete copy prints the help" "0||$("$BIN" help)" "$rc|$err|$out"

echo "== a copy without one of them refuses =="
for part in "${PARTS[@]}"; do
    copy_without "$part"
    run_copy help
    eq "without $part: rc 1, nothing on stdout, one line on stderr" "1||1" "$rc|$out|$(grep -c '' <<<"$err")"
    eq "…that names $part and no other file" "$part" "$(grep -oE '_kbc-[a-z-]+\.sh' <<<"$err")"
done
copy_without "${PARTS[@]}"
run_copy help
eq "without any of them: one line that names them all" "1|1|${PARTS[*]}" \
   "$rc|$(grep -c '' <<<"$err")|$(grep -oE '_kbc-[a-z-]+\.sh' <<<"$err" | LC_ALL=C sort | paste -sd' ' -)"

echo "== a copy beside a shared lib without the display filter refuses =="
copy_without
echo 'unset KB_JQ_C0_DEFS' >> "$COPY/_kb-board-lib.sh"
run_copy help
eq "rc 1, nothing on stdout, one line that names it and the repair" "1||1|true|true" \
   "$rc|$out|$(grep -c '' <<<"$err")|$(has 'predates KB_JQ_C0_DEFS' "$err")|$(has 're-vendor it together with kbcard' "$err")"

echo "== the recipe of docs/INSTALL.md finds every file a copied kbcard reads =="
# The recipe starts with a cd to the checkout in HOME, which is this one here.
ln -s "$(cd "$HERE/.." && pwd)" "$HOME/agent-board-toolkit"
recipe="$(sed -n '/^> cd ~\/agent-board-toolkit\/bin$/,/^> ```$/p' "$HERE/../docs/INSTALL.md" | sed '$d; s/^> //')"
needs="$(bash -c "$recipe")"
# needed_by <file> — the files that the recipe lists for it, one per line.
needed_by() { sed -n "s/^$1 needs: //p" <<<"$needs" | tr ' ' '\n' | grep -v '^$\|^(nothing)$' || true; }
# What kbcard names, and what its _kbc-* files name in turn.
rm -rf "$COPY"; mkdir "$COPY"
for f in kbcard $(needed_by kbcard) $(for p in $(needed_by kbcard | grep '^_kbc-'); do needed_by "$p"; done); do
    cp "$HERE/../bin/$f" "$COPY/"
done
kb_stub_board_config dev 42 'export KB_TITLE_BAR=on'
run_copy --board dev title-check --name 'Show the due date on the card'
eq "a copy of what it lists checks a title against the rules" "0||kbcard: title-check: the title passes the plain-language card rules" \
   "$rc|$out|$err"
for f in _kb-board-lib.sh _card-text-rules.json _kbc-may-archive.py _kbc-archive-lib.py "${PARTS[@]}"; do
    eq "…and holds $f" "true" "$([[ -e "$COPY/$f" ]] && echo true || echo false)"
done

_summary "kbcard-parts-selftest"
