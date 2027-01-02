#!/usr/bin/env bash
# release-pr-body-revert-selftest.sh — what `bin/release-pr-body` says a range ships when it holds
# reverts: which card and DL refs are withheld, and what the body names as reverted or not measured.
# Real fixture repos, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_release-pr-body-lib.sh"

echo "== a card or DL a revert names is not shipped; a reverted change is named in the body (card#11602) =="
# THE DEFECT: `feat: x DL-5 (closes card#7) (#21)` is squash-merged, then `git revert`ed by a direct
# push whose subject is `Revert "feat: x DL-5 (closes card#7) (#21)"`. The manifests read every
# subject in the range for its tokens, the revert's included, so card#7 and DL-5 were SHIPPED and
# the promoter moved card#7 to its released stage with its work gone. A revert is known by git's
# `This reverts commit <sha>` body line, never by its subject; it ships no card or DL of its own,
# and a change it reverts inside the range ships nothing. On separate files, oldest → newest:
#   Z  `feat: z DL-2 (card#3) (#11)` — tagged v0.1.0, so OUTSIDE the range
#   O  `feat: x DL-5 (closes card#7) (#21)` · K `fix: keep DL-6 (card#8) (#23)`
#   R  O reverted by a direct push
#   P  `fix: a (#12) and b card#9` — its `(#12)` is not trailing, so it is no PR number, in this
#      tool as in the promoter (one rule, not two)
#   Y  `fix: y (card#4) (#22)` · Y1 = Y reverted through PR #25 · Y2 = Y1 reverted by a direct
#      push, spelled as git 2.43 and later spell it whatever git wrote it here:
#      `Reapply "fix: y (card#4) (#22)" (#25)` — Y is back, so card#4 ships; #25 does not
#   RZ Z reverted by a direct push — its original shipped before this range
RX="$T/rx"; g init -q "$RX"
_rxc() { echo "$RANDOM" >> "$RX/$1"; g -C "$RX" add "$1"; g -C "$RX" commit -qm "$2"; g -C "$RX" rev-parse HEAD; }
_rxr() { g -C "$RX" revert --no-edit "$1" >/dev/null; g -C "$RX" rev-parse HEAD; }
echo 0 > "$RX/f"; g -C "$RX" add f; g -C "$RX" commit -qm "chore: init"
RX_Z="$(_rxc z "feat: z DL-2 (card#3) (#11)")"; g -C "$RX" tag v0.1.0
RX_O="$(_rxc o "feat: x DL-5 (closes card#7) (#21)")"; RX_K="$(_rxc k "fix: keep DL-6 (card#8) (#23)")"
RX_R="$(_rxr "$RX_O")"
RX_P="$(_rxc p "fix: a (#12) and b card#9")"
RX_Y="$(_rxc y "fix: y (card#4) (#22)")"
RX_Y1="$(_rxr "$RX_Y")"
g -C "$RX" commit -q --amend -m "Revert \"fix: y (card#4) (#22)\" (#25)" -m "This reverts commit $RX_Y."; RX_Y1="$(g -C "$RX" rev-parse HEAD)"
g -C "$RX" revert --no-edit "$RX_Y1" >/dev/null
g -C "$RX" commit -q --amend -m "Reapply \"fix: y (card#4) (#22)\" (#25)" -m "This reverts commit $RX_Y1."; RX_Y2="$(g -C "$RX" rev-parse HEAD)"
RX_RZ="$(_rxr "$RX_Z")"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$RX/.release-pr.json"
_rxh() { g -C "$RX" rev-parse --short "$1"; }
_rx() { (cd "$RX" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
eq "fixture: R carries git's \`This reverts commit\` line naming O" "true" "$(has "This reverts commit $RX_O" "$(g -C "$RX" log -1 --format=%b "$RX_R")")"
RX_RC=0; RX_OUT="$(_rx 2>"$T/rx-err")" || RX_RC=$?
RX_ROWS="$(printf '%s\n' "$RX_OUT" | awk '/^## Bundled/ { p = 1; next } /^## / { p = 0 } p && /^- /')"
eq "a range holding reverts → rc 0" "0" "$RX_RC"
eq "--card-manifest: a reverted change's card, and a card only a revert names, are not shipped" \
   "4 8 9" "$(_rx --card-manifest 2>/dev/null | sort -n | paste -sd' ' -)"
eq "--manifest: the same, for DL refs" "DL-6" "$(_rx --manifest 2>/dev/null | paste -sd' ' -)"
eq "…the body's shipped-cards footer agrees" "true" "$(has '<!-- release-manifest:shipped-cards=' "$RX_OUT")"
eq "…and carries none of 3, 7" "4,8,9" "$(printf '%s\n' "$RX_OUT" | sed -nE 's/^<!-- release-manifest:shipped-cards=([0-9,]*) -->$/\1/p' | tr ',' '\n' | sort -n | paste -sd, -)"
eq "the body names the change reverted inside the range, with the refs it no longer ships" \
   "true" "$(has_line "Reverted in this range, so not shipped by it: #21 (DL-5, card#7), reverted by $(_rxh "$RX_R")." "$RX_OUT")"
eq "…and the change this range reverts that shipped before it" \
   "true" "$(has_line "Reverted by this range, shipped before it: #11 (DL-2, card#3), reverted by $(_rxh "$RX_RZ")." "$RX_OUT")"
eq "…a reapplied change is not named reverted, and neither is the revert that was itself reverted" \
   "false|false" "$(has '#22' "$(printf '%s\n' "$RX_OUT" | grep '^Reverted' || true)")|$(has '#25' "$(printf '%s\n' "$RX_OUT" | grep '^Reverted' || true)")"
eq "…both lines sit inside the generated \`## Bundled\` section, never under an H2 of their own" \
   "## Bundled (generated — do not hand-edit)" "$(printf '%s\n' "$RX_OUT" | awk '/^## / { h = $0 } /^Reverted/ { print h; exit }')"
eq "\`fix: a (#12) and b\` is no PR number: its row carries none" "true" "$(has_line "- (\`card#9\`) fix: a (#12) and b card#9" "$RX_ROWS")"
eq "a direct-push \`Reapply \"… (#22)\" (#25)\` of revert-PR #25 carries no PR number" \
   "true" "$(has_line "- (\`card#4\`) Reapply \"fix: y (card#4) (#22)\" (#25)" "$RX_ROWS")"

# THE SHARED PRIMITIVE'S OWN ANSWER, which bin/promote-released-cards reads instead of parsing a
# subject of its own: `<class> US <sha> US <shipped pr> US <related sha(s)> US <shipped text>`.
RX_CC="$(cd "$RX" && "$BIN" --classify-commits --base v0.1.0 --head HEAD 2>&1)" && RX_CC_RC=0 || RX_CC_RC=$?
_rxcc() { printf '%s\n' "$RX_CC" | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "--classify-commits → rc 0" "0" "$RX_CC_RC"
eq "…O is reverted by R and ships nothing" "reverted||$RX_R|" "$(_rxcc "$RX_O")"
eq "…R is a revert of O: no PR, no shipped text" "revert||$RX_O|" "$(_rxcc "$RX_R")"
eq "…K ships #23 and its subject" "shipped|23||fix: keep DL-6 (card#8) (#23)" "$(_rxcc "$RX_K")"
eq "…P ships no PR number" "shipped|||fix: a (#12) and b card#9" "$(_rxcc "$RX_P")"
eq "…Y is back, and ships #22" "shipped|22||fix: y (card#4) (#22)" "$(_rxcc "$RX_Y")"
eq "…Y1, revert-PR #25, was itself reverted and ships nothing" "revert-reverted||$RX_Y2|" "$(_rxcc "$RX_Y1")"
eq "…Y2, the direct-push reapply, has no PR number of its own, and ships only the token-less text after its quote" "revert||$RX_Y1| (#25)" "$(_rxcc "$RX_Y2")"
eq "…RZ reverts Z, which is outside the range" "revert||$RX_Z|" "$(_rxcc "$RX_RZ")"
eq "…one row per non-merge commit in the range, and no other" \
   "$(g -C "$RX" rev-list --no-merges v0.1.0..HEAD | sort)" "$(printf '%s\n' "$RX_CC" | awk 'BEGIN { FS = "\037" } { print $2 }' | sort)"
RX_CC_BAD_RC=0; (cd "$RX" && "$BIN" --classify-commits --head HEAD) >/dev/null 2>&1 || RX_CC_BAD_RC=$?
eq "--classify-commits without --base refuses rc 2 rather than fetching or guessing one" "2" "$RX_CC_BAD_RC"

# A REVERTED MERGE COMMIT takes back every commit on its merged side: `git revert -m 1` of a PR merged
# with a merge commit names the merge in its body line, and the merge is no row of commit_rows' own
# (it reads non-merge commits), so the side commit is what must stop shipping.
MX="$T/mx"; g init -q "$MX"
echo 0 > "$MX/f"; g -C "$MX" add f; g -C "$MX" commit -qm "chore: init"; g -C "$MX" tag v0.1.0
g -C "$MX" checkout -qb m; echo 1 > "$MX/m"; g -C "$MX" add m; g -C "$MX" commit -qm "feat: m DL-8 (card#10) (#30)"
g -C "$MX" checkout -q main; echo 2 > "$MX/o"; g -C "$MX" add o; g -C "$MX" commit -qm "fix: other (#29)"
g -C "$MX" merge -q --no-ff m -m "Merge pull request #31 from acme/m"; MX_M="$(g -C "$MX" rev-parse HEAD)"
g -C "$MX" revert --no-edit -m 1 "$MX_M" >/dev/null; MX_R="$(g -C "$MX" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$MX/.release-pr.json"
_mx() { (cd "$MX" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
eq "fixture: the merge's revert names the merge in its body line" "true" "$(has "This reverts commit $MX_M" "$(g -C "$MX" log -1 --format=%b "$MX_R")")"
eq "a reverted merge: the card on its merged side is not shipped" "" "$(_mx --card-manifest 2>/dev/null)"
eq "…nor its DL" "" "$(_mx --manifest 2>/dev/null)"
eq "…and the body names the side commit as reverted in the range" \
   "true" "$(has_line "Reverted in this range, so not shipped by it: #30 (DL-8, card#10), reverted by $(g -C "$MX" rev-parse --short "$MX_R")." "$(_mx 2>/dev/null)")"
eq "…and the reverted merge, which is IN the range, is not named as shipped before it" \
   "false" "$(has "Reverted by this range, shipped before it" "$(_mx 2>/dev/null)")"

# A SQUASH WHOSE BRANCH REVERTED A DEV COMMIT is a revert by its body line — GitHub's squash body
# (COMMIT_MESSAGES) keeps the branch revert's `This reverts commit W.`, and W is an ancestor — but
# its own subject is the PR's title, and the refs there ship. W, taken back by it, ships nothing.
QX="$T/qx"; g init -q "$QX"
echo 0 > "$QX/f"; g -C "$QX" add f; g -C "$QX" commit -qm "chore: init"; g -C "$QX" tag v0.1.0
echo 1 > "$QX/w"; g -C "$QX" add w; g -C "$QX" commit -qm "feat: temp workaround DL-3 (#30)"; QX_W="$(g -C "$QX" rev-parse HEAD)"
g -C "$QX" rm -q w; echo 2 > "$QX/n"; g -C "$QX" add n
g -C "$QX" commit -qm "feat: new thing DL-77 (closes card#50) (#40)" -m "* wip

* Revert \"feat: temp workaround DL-3 (#30)\"

This reverts commit $QX_W."; QX_S="$(g -C "$QX" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$QX/.release-pr.json"
_qx() { (cd "$QX" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
eq "a squash carrying a branch revert's body line still ships its own DL" "DL-77" "$(_qx --manifest 2>/dev/null | paste -sd' ' -)"
eq "…and its own card" "50" "$(_qx --card-manifest 2>/dev/null | paste -sd' ' -)"
eq "…and is credited its own PR" "true" "$(has_line "- **#40** (\`DL-77\`) feat: new thing DL-77 (closes card#50)" "$(_qx 2>/dev/null)")"
eq "…while the commit it reverted is named reverted in the range" \
   "true" "$(has_line "Reverted in this range, so not shipped by it: #30 (DL-3), reverted by $(g -C "$QX" rev-parse --short "$QX_S")." "$(_qx 2>/dev/null)")"

# A SHALLOW CLONE CANNOT READ WHAT A REVERT REVERTS, so that commit is not measured: it ships
# nothing, and the body says so by name rather than leaving its refs out in silence. History:
# init · T `feat: t DL-9 (card#6) (#60)` · B (tagged v0.1.0) · RT = T reverted by a direct push ·
# Q `feat: q (card#5) (#62)`; a depth-3 clone holds Q, RT and B, not T.
SX="$T/sx-src"; g init -q "$SX"
echo 0 > "$SX/f"; g -C "$SX" add f; g -C "$SX" commit -qm "chore: init"
echo 1 > "$SX/t"; g -C "$SX" add t; g -C "$SX" commit -qm "feat: t DL-9 (card#6) (#60)"; SX_T="$(g -C "$SX" rev-parse HEAD)"
echo 2 > "$SX/b"; g -C "$SX" add b; g -C "$SX" commit -qm "chore: base"; g -C "$SX" tag v0.1.0
g -C "$SX" revert --no-edit "$SX_T" >/dev/null; SX_RT="$(g -C "$SX" rev-parse HEAD)"
echo 3 > "$SX/q"; g -C "$SX" add q; g -C "$SX" commit -qm "feat: q (card#5) (#62)"
rm -rf "$T/sx"; g clone -q --depth 3 "file://$SX" "$T/sx" 2>/dev/null
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$T/sx/.release-pr.json"
eq "fixture: the clone is shallow and cannot read T" \
   "true|false" "$(g -C "$T/sx" rev-parse --is-shallow-repository)|$(g -C "$T/sx" cat-file -e "$SX_T^{commit}" 2>/dev/null && echo true || echo false)"
_sx() { (cd "$T/sx" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
eq "shallow: the unmeasured revert's card is not shipped" "5" "$(_sx --card-manifest 2>/dev/null | paste -sd' ' -)"
eq "shallow: nor its DL" "" "$(_sx --manifest 2>/dev/null)"
SX_OUT="$(_sx 2>/dev/null)" || true
eq "shallow: the body names the revert as not measured, by short sha" \
   "true" "$(has "Not measured for a revert: $(g -C "$T/sx" rev-parse --short "$SX_RT")" "$SX_OUT")"
eq "shallow: --classify-commits says unmeasured, never shipped" \
   "unmeasured" "$(cd "$T/sx" && "$BIN" --classify-commits --base v0.1.0 --head HEAD | awk -v s="$SX_RT" 'BEGIN { FS = "\037" } $2 == s { print $1 }')"

echo "== a squash body that reverts a dev commit AND a branch commit: the dev commit is in doubt, the squash ships (card#11652) =="
# THE DEFECT: a PR branch reverts dev commit W, then reapplies it. GitHub's default squash body
# (COMMIT_MESSAGES) lists each branch commit as `* <subject>` and its message, so it carries BOTH
# `This reverts commit W.` (an ancestor) and the reapply's `This reverts commit <B>.`, B being the
# branch-only revert. The body names no branch commit's own sha, so it cannot say the second line
# cancels the first; the generator read the squash as a revert of W, dropped W's card and DL, and
# named W `Reverted in this range` although W is live. The answer now: W is not measured — withheld,
# never called reverted — in a clone that can read the branch commits and in one that cannot alike;
# the squash is certainly live and a revert, so it ships its own PR and title.
# The branch commits are made by real `git revert`, and the squash body is built from them.
NX="$T/nx"; g init -q "$NX"
echo 0 > "$NX/f"; g -C "$NX" add f; g -C "$NX" commit -qm "chore: init"; g -C "$NX" tag v0.1.0
echo 1 > "$NX/w"; g -C "$NX" add w; g -C "$NX" commit -qm "feat: w DL-4 (card#11) (#30)"; NX_W="$(g -C "$NX" rev-parse HEAD)"
echo 1 > "$NX/k"; g -C "$NX" add k; g -C "$NX" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$NX" checkout -qb br
g -C "$NX" revert --no-edit "$NX_W" >/dev/null; NX_B="$(g -C "$NX" rev-parse HEAD)"
g -C "$NX" revert --no-edit "$NX_B" >/dev/null
echo 2 > "$NX/n"; g -C "$NX" add n; g -C "$NX" commit -qm "feat: z wip"
NX_MSG="$(g -C "$NX" log --reverse --format='* %s%n%n%b' main..br)"
g -C "$NX" checkout -q main; g -C "$NX" merge -q --squash br >/dev/null
g -C "$NX" commit -qm "feat: z DL-77 (closes card#12) (#40)" -m "$NX_MSG"; NX_S="$(g -C "$NX" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$NX/.release-pr.json"
_nx() { (cd "$NX" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
_nxcc() { (cd "$NX" && "$BIN" --classify-commits --base v0.1.0 --head HEAD) | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "fixture: the squash body carries W's revert line and the reapply's line naming the branch revert" \
   "true|true" "$(has "This reverts commit $NX_W" "$(g -C "$NX" log -1 --format=%b "$NX_S")")|$(has "This reverts commit $NX_B" "$(g -C "$NX" log -1 --format=%b "$NX_S")")"
eq "branch kept: W is not measured, possibly taken back by the squash — never \`reverted\`" "unmeasured||$NX_S|" "$(_nxcc "$NX_W")"
g -C "$NX" branch -qD br; g -C "$NX" reflog expire --expire=now --all; g -C "$NX" gc -q --prune=now
eq "fixture: with the branch deleted and pruned, the branch revert is unreadable" \
   "false" "$(g -C "$NX" cat-file -e "$NX_B^{commit}" 2>/dev/null && echo true || echo false)"
eq "branch deleted: W is not measured, possibly taken back by the squash" "unmeasured||$NX_S|" "$(_nxcc "$NX_W")"
eq "…and the squash is a revert of W that ships its own PR and title" \
   "revert|40|$NX_W|feat: z DL-77 (closes card#12) (#40)" "$(_nxcc "$NX_S")"
eq "…the cards: K's and the squash's ship, W's (live, but unproven) is withheld" "8 12" "$(_nx --card-manifest 2>/dev/null | sort -n | paste -sd' ' -)"
eq "…and the DLs" "DL-6 DL-77" "$(_nx --manifest 2>/dev/null | sort | paste -sd' ' -)"
NX_OUT="$(_nx 2>/dev/null)" || true
eq "…the body never calls W reverted" "false" "$(has "Reverted in this range" "$NX_OUT")"
eq "…it names W, the squash that may take it back, and why, as not measured" \
   "true" "$(has_line "Not measured for a revert: #30, which $(g -C "$NX" rev-parse --short "$NX_S") may take back (its body also reverts a commit only its PR branch had, which may be a reapply of this one) — nothing these name is in a manifest; check each by hand." "$NX_OUT")"

# SHAPE (b): the branch really reverts W, and ALSO reverts a commit of its own. The squash body has
# the same two kinds of line, so W is in doubt here too (the body cannot tell this from a reapply) —
# W is withheld, never shipped — while the squash ships its own PR and title.
QB="$T/qb"; g init -q "$QB"
echo 0 > "$QB/f"; g -C "$QB" add f; g -C "$QB" commit -qm "chore: init"; g -C "$QB" tag v0.1.0
echo 1 > "$QB/w"; g -C "$QB" add w; g -C "$QB" commit -qm "feat: w DL-4 (card#11) (#30)"; QB_W="$(g -C "$QB" rev-parse HEAD)"
g -C "$QB" checkout -qb br
echo 2 > "$QB/b"; g -C "$QB" add b; g -C "$QB" commit -qm "feat: b wip"; g -C "$QB" revert --no-edit HEAD >/dev/null
g -C "$QB" revert --no-edit "$QB_W" >/dev/null
echo 3 > "$QB/n"; g -C "$QB" add n; g -C "$QB" commit -qm "feat: q"
QB_MSG="$(g -C "$QB" log --reverse --format='* %s%n%n%b' main..br)"
g -C "$QB" checkout -q main; g -C "$QB" merge -q --squash br >/dev/null
g -C "$QB" commit -qm "feat: q DL-78 (closes card#13) (#41)" -m "$QB_MSG"; QB_S="$(g -C "$QB" rev-parse HEAD)"
g -C "$QB" branch -qD br
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$QB/.release-pr.json"
_qbcc() { (cd "$QB" && "$BIN" --classify-commits --base v0.1.0 --head HEAD) | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "fixture: the squash body reverts W and a branch-only commit, and W is gone from the tree" \
   "true|2|false" "$(has "This reverts commit $QB_W" "$(g -C "$QB" log -1 --format=%b)")|$(g -C "$QB" log -1 --format=%b | grep -c '^This reverts commit ')|$(test -f "$QB/w" && echo true || echo false)"
eq "shape (b): the squash ships its own PR and title, and W is withheld as not measured" \
   "revert|41|$QB_W|feat: q DL-78 (closes card#13) (#41)+unmeasured||$QB_S|" "$(_qbcc "$QB_S")+$(_qbcc "$QB_W")"
eq "…so the squash's card ships and W's does not" "13" "$(cd "$QB" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD --card-manifest 2>/dev/null | paste -sd' ' -)"

echo "== \`git revert -m 2\` of a merge takes back the MAINLINE side, which the kept parent names (card#11652) =="
# THE DEFECT: the merge arm always took back `^1..merge`, the merged side. `git revert -m 2 M` keeps
# parent 2 and takes back what M brought in relative to it — the mainline commit — and git says so
# in the body: `This reverts commit M, reversing` / `changes made to <parent 2>.`. The side shipped
# as reverted and the mainline change, actually undone, shipped.
M2="$T/m2"; g init -q "$M2"
echo 0 > "$M2/f"; g -C "$M2" add f; g -C "$M2" commit -qm "chore: init"; g -C "$M2" tag v0.1.0
g -C "$M2" checkout -qb s; echo 1 > "$M2/s"; g -C "$M2" add s; g -C "$M2" commit -qm "feat: s DL-8 (card#20) (#31)"; M2_S="$(g -C "$M2" rev-parse HEAD)"
g -C "$M2" checkout -q main; echo 2 > "$M2/m"; g -C "$M2" add m; g -C "$M2" commit -qm "fix: m DL-9 (card#21) (#29)"; M2_L="$(g -C "$M2" rev-parse HEAD)"
g -C "$M2" merge -q --no-ff s -m "Merge pull request #32 from acme/s"; M2_M="$(g -C "$M2" rev-parse HEAD)"
g -C "$M2" revert --no-edit -m 2 "$M2_M" >/dev/null; M2_R="$(g -C "$M2" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$M2/.release-pr.json"
_m2() { (cd "$M2" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@"); }
_m2cc() { (cd "$M2" && "$BIN" --classify-commits --base v0.1.0 --head HEAD) | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "fixture: the merge kept parent 2, and git's body line names it" \
   "true|true" "$(has "changes made to $(g -C "$M2" rev-parse "$M2_M^2")" "$(g -C "$M2" log -1 --format=%b "$M2_R")")|$(test -f "$M2/s" && test ! -f "$M2/m" && echo true || echo false)"
eq "-m 2: the mainline commit is reverted by it" "reverted||$M2_R|" "$(_m2cc "$M2_L")"
eq "…and the side commit ships" "shipped|31||feat: s DL-8 (card#20) (#31)" "$(_m2cc "$M2_S")"
eq "…so the side's card ships and the mainline's does not" "20" "$(_m2 --card-manifest 2>/dev/null | paste -sd' ' -)"
eq "…and the side's DL" "DL-8" "$(_m2 --manifest 2>/dev/null | paste -sd' ' -)"
eq "…and the body names the mainline change as reverted in the range" \
   "true" "$(has_line "Reverted in this range, so not shipped by it: #29 (DL-9, card#21), reverted by $(g -C "$M2" rev-parse --short "$M2_R")." "$(_m2 2>/dev/null)")"
# THE SAME REVERT WITH ITS `changes made to` LINE EDITED AWAY: which side it took back is unknown, so
# every commit the merge brought in is not measured; the revert itself is still a live revert.
g -C "$M2" commit -q --amend -m "$(g -C "$M2" log -1 --format=%B | sed '/^changes made to /d')"; M2_R2="$(g -C "$M2" rev-parse HEAD)"
eq "fixture: the edited revert still names the merge, and no kept parent" \
   "true|false" "$(has "This reverts commit $M2_M" "$(g -C "$M2" log -1 --format=%b)")|$(has "changes made to" "$(g -C "$M2" log -1 --format=%b)")"
eq "no kept parent: the revert is still a revert of the merge" "revert||$M2_M|" "$(_m2cc "$M2_R2")"
eq "…and neither side ships" "unmeasured||$M2_R2||unmeasured||$M2_R2|" "$(_m2cc "$M2_L")|$(_m2cc "$M2_S")"
eq "…no card ships" "" "$(_m2 --card-manifest 2>/dev/null)"
eq "…and the body names both, and why" \
   "true|true" "$(has "#29, which $(g -C "$M2" rev-parse --short "$M2_R2") may take back (it reverts a merge this commit came in by, and names no parent of that merge as the one kept)" "$(_m2 2>/dev/null)")|$(has "#31, which $(g -C "$M2" rev-parse --short "$M2_R2") may take back" "$(_m2 2>/dev/null)")"

# A `-m 2` REVERT OF A MERGE FROM BEFORE THE RANGE: what it undid is the mainline #29, and the body's
# "shipped before it" line must name #29 — not the merge's own #32, whose side was KEPT.
MB="$T/mb"; g init -q "$MB"
echo 0 > "$MB/f"; g -C "$MB" add f; g -C "$MB" commit -qm "chore: init"
g -C "$MB" checkout -qb s; echo 1 > "$MB/s"; g -C "$MB" add s; g -C "$MB" commit -qm "feat: s DL-8 (card#20) (#31)"
g -C "$MB" checkout -q main; echo 2 > "$MB/m"; g -C "$MB" add m; g -C "$MB" commit -qm "fix: m DL-9 (card#21) (#29)"
g -C "$MB" merge -q --no-ff s -m "Merge pull request #32 from acme/s"; g -C "$MB" tag v0.1.0
g -C "$MB" revert --no-edit -m 2 HEAD >/dev/null; MB_R="$(g -C "$MB" rev-parse --short HEAD)"
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$MB/.release-pr.json"
MB_OUT="$(cd "$MB" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>/dev/null)" || true
eq "-m 2 from before the range: the body names the mainline #29 as reverted, not the kept side's #32" \
   "true|false" "$(has_line "Reverted by this range, shipped before it: #29 (DL-9, card#21), reverted by $MB_R." "$MB_OUT")|$(has "#32" "$(printf '%s\n' "$MB_OUT" | grep '^Reverted' || true)")"

echo "== a revert not measured in a shallow clone leaves the commit it CAN read unshipped, not shipped (card#11652) =="
# The sibling of the squash case: a squash whose branch reverted both T (cut off by the shallow
# clone) and W (in the range). T's line cannot be read, so the squash is not measured; W, which the
# squash readably reverts, used to stay `shipped` beside it — its card promoted with its work gone.
SW="$T/sw-src"; g init -q "$SW"
echo 0 > "$SW/f"; g -C "$SW" add f; g -C "$SW" commit -qm "chore: init"
echo 1 > "$SW/t"; g -C "$SW" add t; g -C "$SW" commit -qm "feat: t DL-9 (card#6) (#60)"; SW_T="$(g -C "$SW" rev-parse HEAD)"
echo 2 > "$SW/b"; g -C "$SW" add b; g -C "$SW" commit -qm "chore: base"; g -C "$SW" tag v0.1.0
echo 3 > "$SW/w"; g -C "$SW" add w; g -C "$SW" commit -qm "feat: w (card#7) (#61)"; SW_W="$(g -C "$SW" rev-parse HEAD)"
g -C "$SW" checkout -qb br
g -C "$SW" revert --no-edit "$SW_T" >/dev/null; g -C "$SW" revert --no-edit "$SW_W" >/dev/null
SW_MSG="$(g -C "$SW" log --reverse --format='* %s%n%n%b' main..br)"
g -C "$SW" checkout -q main; g -C "$SW" merge -q --squash br >/dev/null
g -C "$SW" commit -qm "chore: drop t and w (#62)" -m "$SW_MSG"; SW_S="$(g -C "$SW" rev-parse HEAD)"
rm -rf "$T/sw"; g clone -q --depth 3 "file://$SW" "$T/sw" 2>/dev/null
eq "fixture: the clone is shallow, cannot read T, and can read W" \
   "true|false|true" "$(g -C "$T/sw" rev-parse --is-shallow-repository)|$(g -C "$T/sw" cat-file -e "$SW_T^{commit}" 2>/dev/null && echo true || echo false)|$(g -C "$T/sw" cat-file -e "$SW_W^{commit}" 2>/dev/null && echo true || echo false)"
_swcc() { (cd "$T/sw" && "$BIN" --classify-commits --base v0.1.0 --head HEAD) | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "shallow: W, which the unmeasured squash readably reverts, is not measured either — never shipped" \
   "unmeasured|||+unmeasured||$SW_S|" "$(_swcc "$SW_S")+$(_swcc "$SW_W")"

echo "== a revert whose \`This reverts commit\` line names a commit a rebase or cherry-pick rewrote (card#11662) =="
# THE DEFECT: a line whose sha is not an ancestor of the commit carrying it was ignored. A branch that
# commits `feat: x` and reverts it, rebased onto dev and fast-forwarded, lands copies of both: the
# revert's line still names the PRE-rebase commit, which is no ancestor (and is unreadable once the
# branch is deleted), so the revert was an ordinary commit and the reverted copy shipped its card. The
# answer now: a commit of the range before the revert that carries the subject the revert quotes, or
# the change the revert undoes, is NOT MEASURED — withheld, possibly taken back — never shipped.
# Every rewrite here is a real `git rebase` or `git cherry-pick`.
_rwcfg() { echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+"}' > "$1/.release-pr.json"; }
_rwcc() { (cd "$1" && "$BIN" --classify-commits --base v0.1.0 --head HEAD) | awk -v s="$2" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
_rwq() { local d="$1"; shift; (cd "$d" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@" 2>/dev/null) | sort | paste -sd' ' -; }
_rwgone() { g -C "$1" reflog expire --expire=now --all; g -C "$1" gc -q --prune=now; }
_rwreadable() { g -C "$1" cat-file -e "$2^{commit}" 2>/dev/null && echo true || echo false; }
_rwanc() { g -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null && echo true || echo false; }
_rwh() { g -C "$1" rev-parse --short "$2"; }
RW_WHY="its \`This reverts commit\` line names a commit that is not in its history (a rebase or a cherry-pick rewrote it), and this commit has that commit's subject or the change it undoes"

# REBASED: dev gets K while the branch holds A `feat: x DL-5 (card#5)` and R = A reverted; the branch
# is rebased onto dev and dev fast-forwards to it.
RB="$T/rw-rebase"; g init -q "$RB"
echo 0 > "$RB/f"; g -C "$RB" add f; g -C "$RB" commit -qm "chore: init"; g -C "$RB" tag v0.1.0
g -C "$RB" checkout -qb br
echo 1 > "$RB/x"; g -C "$RB" add x; g -C "$RB" commit -qm "feat: x DL-5 (card#5)"; RB_A0="$(g -C "$RB" rev-parse HEAD)"
g -C "$RB" revert --no-edit HEAD >/dev/null
g -C "$RB" checkout -q main; echo 1 > "$RB/k"; g -C "$RB" add k; g -C "$RB" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$RB" checkout -q br; g -C "$RB" rebase -q main; g -C "$RB" checkout -q main; g -C "$RB" merge -q --ff-only br
RB_R="$(g -C "$RB" rev-parse HEAD)"; RB_A="$(g -C "$RB" rev-parse HEAD^)"
_rwcfg "$RB"
eq "fixture (rebase, branch kept): the revert's line names the pre-rebase commit — readable, no ancestor" \
   "true|true|false" "$(has "This reverts commit $RB_A0" "$(g -C "$RB" log -1 --format=%b)")|$(_rwreadable "$RB" "$RB_A0")|$(_rwanc "$RB" "$RB_A0" "$RB_R")"
eq "rebase, branch kept: the rebased copy of x is not measured, possibly taken back by the revert" "unmeasured||$RB_R|" "$(_rwcc "$RB" "$RB_A")"
g -C "$RB" branch -qD br; _rwgone "$RB"
eq "fixture (rebase, branch deleted): the pre-rebase commit is unreadable" "false" "$(_rwreadable "$RB" "$RB_A0")"
eq "rebase, branch deleted: the rebased copy of x is not measured, possibly taken back by the revert" "unmeasured||$RB_R|" "$(_rwcc "$RB" "$RB_A")"
eq "…the revert is a revert of that copy, shipping no PR and no text" "revert||$RB_A|" "$(_rwcc "$RB" "$RB_R")"
eq "…card#5 is withheld, K's card ships" "8" "$(_rwq "$RB" --card-manifest)"
eq "…and DL-5 is withheld" "DL-6" "$(_rwq "$RB" --manifest)"
eq "…the body names the copy as not measured, the revert that may take it back, and why" \
   "true" "$(has "Not measured for a revert: $(_rwh "$RB" "$RB_A"), which $(_rwh "$RB" "$RB_R") may take back ($RW_WHY)" "$(cd "$RB" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>/dev/null)")"

# THE SAME HISTORY IN A SHALLOW CLONE: the revert's line is unreadable there, so the revert is not
# measured (it may name an ancestor the clone cut off) — and its copy is still searched for, so the
# rebased copy of x is withheld exactly as in the full clone, never shipped beside it.
rm -rf "$T/rw-rebase-shal"; g clone -q --no-local --depth 3 --no-single-branch "file://$RB" "$T/rw-rebase-shal" 2>/dev/null
g -C "$T/rw-rebase-shal" fetch -q --depth 4 origin 2>/dev/null
_rwcfg "$T/rw-rebase-shal"
RBS_BASE="$(g -C "$T/rw-rebase-shal" rev-parse "HEAD~3")"
_rwscc() { (cd "$T/rw-rebase-shal" && "$BIN" --classify-commits --base "$RBS_BASE" --head HEAD) | awk -v s="$1" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "fixture (rebase, shallow): the clone is shallow, holds the copy of x, and cannot read what the revert's line names" \
   "true|true|false" "$(g -C "$T/rw-rebase-shal" rev-parse --is-shallow-repository)|$(_rwreadable "$T/rw-rebase-shal" "$RB_A")|$(_rwreadable "$T/rw-rebase-shal" "$RB_A0")"
eq "rebase, shallow: the revert is not measured, and the copy of x is not measured beside it — never shipped" \
   "unmeasured|||+unmeasured||$RB_R|" "$(_rwscc "$RB_R")+$(_rwscc "$RB_A")"
eq "…card#5 is withheld" "8" "$(cd "$T/rw-rebase-shal" && "$BIN" --version 0.2.0 --base "$RBS_BASE" --head HEAD --card-manifest 2>/dev/null | sort | paste -sd' ' -)"

# A CLASSIFICATION THAT CANNOT SEARCH FAILS, IT DOES NOT SHIP: with the range the copies are searched
# in unset, the run must stop rather than read "no copy" and ship the copy. Driven on a copy of the
# tool whose --classify-commits path asks about and classifies `$BASE..$HEAD_REF` without setting RANGE.
mkdir -p "$T/rw-norange"
sed -e '/^  RANGE="\$BASE\.\.\$HEAD_REF"$/d' -e 's/^  \(range_prs\|commit_rows\) "\$RANGE"$/  \1 "$BASE..$HEAD_REF"/' "$BIN" > "$T/rw-norange/release-pr-body"; chmod +x "$T/rw-norange/release-pr-body"
eq "fixture: the copy differs from the tool by exactly those three lines" "3|1" "$(diff "$BIN" "$T/rw-norange/release-pr-body" | grep -c '^<')|$(grep -c '^  commit_rows "\$BASE\.\.\$HEAD_REF"$' "$T/rw-norange/release-pr-body")"
RW_NR_RC=0; RW_NR_OUT="$(cd "$RB" && "$T/rw-norange/release-pr-body" --classify-commits --base v0.1.0 --head HEAD 2>&1)" || RW_NR_RC=$?
eq "RANGE unset: --classify-commits exits 2, naming why, and classifies nothing as shipped" \
   "2|true|false" "$RW_NR_RC|$(has "revert_scan needs RANGE" "$RW_NR_OUT")|$(has "shipped"$'\037'"$RB_A" "$RW_NR_OUT")"

# CHERRY-PICKED: a topic branch holds C `feat: c DL-7 (card#6)` and RC = C reverted; both are
# cherry-picked onto the release line, then the topic branch is deleted.
CP="$T/rw-pick"; g init -q "$CP"
echo 0 > "$CP/f"; g -C "$CP" add f; g -C "$CP" commit -qm "chore: init"; g -C "$CP" tag v0.1.0
g -C "$CP" checkout -qb topic
echo 1 > "$CP/c"; g -C "$CP" add c; g -C "$CP" commit -qm "feat: c DL-7 (card#6)"; CP_C0="$(g -C "$CP" rev-parse HEAD)"
g -C "$CP" revert --no-edit HEAD >/dev/null; CP_R0="$(g -C "$CP" rev-parse HEAD)"
g -C "$CP" checkout -q main; echo 1 > "$CP/k"; g -C "$CP" add k; g -C "$CP" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$CP" cherry-pick "$CP_C0" >/dev/null; CP_C="$(g -C "$CP" rev-parse HEAD)"
g -C "$CP" cherry-pick "$CP_R0" >/dev/null; CP_R="$(g -C "$CP" rev-parse HEAD)"
_rwcfg "$CP"
eq "fixture (cherry-pick, topic kept): the picked revert's line names the topic commit — readable, no ancestor" \
   "true|true|false" "$(has "This reverts commit $CP_C0" "$(g -C "$CP" log -1 --format=%b)")|$(_rwreadable "$CP" "$CP_C0")|$(_rwanc "$CP" "$CP_C0" "$CP_R")"
eq "cherry-pick, topic kept: the picked copy of c is not measured, possibly taken back by the picked revert" "unmeasured||$CP_R|" "$(_rwcc "$CP" "$CP_C")"
g -C "$CP" branch -qD topic; _rwgone "$CP"
eq "fixture (cherry-pick, topic deleted): the topic commit is unreadable" "false" "$(_rwreadable "$CP" "$CP_C0")"
eq "cherry-pick, topic deleted: the picked copy of c is not measured, possibly taken back by the picked revert" "unmeasured||$CP_R|" "$(_rwcc "$CP" "$CP_C")"
eq "…card#6 is withheld, K's card ships" "8" "$(_rwq "$CP" --card-manifest)"

# REWORDED: the same rebase, with the original's subject reworded on the way (`git rebase -i`,
# `reword`), so the subject the revert quotes is on no commit. The change it undoes still is.
RR="$T/rw-reword"; g init -q "$RR"
echo 0 > "$RR/f"; g -C "$RR" add f; g -C "$RR" commit -qm "chore: init"; g -C "$RR" tag v0.1.0
g -C "$RR" checkout -qb br
echo 1 > "$RR/x"; g -C "$RR" add x; g -C "$RR" commit -qm "feat: x DL-5 (card#5)"; RR_A0="$(g -C "$RR" rev-parse HEAD)"
g -C "$RR" revert --no-edit HEAD >/dev/null
g -C "$RR" checkout -q main; echo 1 > "$RR/k"; g -C "$RR" add k; g -C "$RR" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$RR" checkout -q br
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="sed -i '1s/.*/feat: x, reworded DL-5 (card#5)/'" g -C "$RR" rebase -q -i main >/dev/null 2>&1
g -C "$RR" checkout -q main; g -C "$RR" merge -q --ff-only br; g -C "$RR" branch -qD br; _rwgone "$RR"
RR_R="$(g -C "$RR" rev-parse HEAD)"; RR_A="$(g -C "$RR" rev-parse HEAD^)"
_rwcfg "$RR"
eq "fixture (reworded): the copy's subject is reworded, the revert still quotes the old one, the original is unreadable" \
   "feat: x, reworded DL-5 (card#5)|Revert \"feat: x DL-5 (card#5)\"|false" "$(g -C "$RR" log -1 --format=%s "$RR_A")|$(g -C "$RR" log -1 --format=%s "$RR_R")|$(_rwreadable "$RR" "$RR_A0")"
eq "reworded: the copy is still not measured — the revert undoes exactly its change" "unmeasured||$RR_R|" "$(_rwcc "$RR" "$RR_A")"
eq "…card#5 is withheld" "8" "$(_rwq "$RR" --card-manifest)"

# BY SUBJECT ALONE: a PR branch holds A `feat: a DL-3 (card#9)` and a fixup; it is squash-merged
# as `feat: a DL-3 (card#9) (#30)`, and a later direct push `git revert`s the branch's A, then the branch is
# deleted. The squash's change is A's AND the fixup's, so it is not the one the revert undoes: only
# the subject the revert quotes, its `(#30)` set aside, points at the squash.
SO="$T/rw-subject"; g init -q "$SO"
echo 0 > "$SO/f"; g -C "$SO" add f; g -C "$SO" commit -qm "chore: init"; g -C "$SO" tag v0.1.0
g -C "$SO" checkout -qb br
echo 1 > "$SO/a"; g -C "$SO" add a; g -C "$SO" commit -qm "feat: a DL-3 (card#9)"; SO_A0="$(g -C "$SO" rev-parse HEAD)"
echo 1 > "$SO/a2"; g -C "$SO" add a2; g -C "$SO" commit -qm "fixup: a"
g -C "$SO" checkout -q main; echo 1 > "$SO/k"; g -C "$SO" add k; g -C "$SO" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$SO" merge -q --squash br >/dev/null; g -C "$SO" commit -qm "feat: a DL-3 (card#9) (#30)"; SO_S="$(g -C "$SO" rev-parse HEAD)"
g -C "$SO" revert --no-edit "$SO_A0" >/dev/null; SO_R="$(g -C "$SO" rev-parse HEAD)"
g -C "$SO" branch -qD br; _rwgone "$SO"
_rwcfg "$SO"
eq "fixture (by subject): the branch commit is unreadable, and its revert took \`a\` out of the tree" \
   "false|false" "$(_rwreadable "$SO" "$SO_A0")|$(test -f "$SO/a" && echo true || echo false)"
eq "by subject: the squash carrying the quoted subject is not measured, possibly taken back by the revert" "unmeasured||$SO_R|" "$(_rwcc "$SO" "$SO_S")"
eq "…card#9 is withheld" "8" "$(_rwq "$SO" --card-manifest)"

# A REBASED REVERT AND REAPPLY: the branch commits A, reverts it (R) and reverts that (P, a reapply),
# then is rebased and fast-forwarded. P's copy may take back R's copy, which may take back A's: none
# is certain, so A — live in the tree — is withheld rather than shipped on a guess.
RP="$T/rw-reapply"; g init -q "$RP"
echo 0 > "$RP/f"; g -C "$RP" add f; g -C "$RP" commit -qm "chore: init"; g -C "$RP" tag v0.1.0
g -C "$RP" checkout -qb br
echo 1 > "$RP/x"; g -C "$RP" add x; g -C "$RP" commit -qm "feat: x DL-5 (card#5)"
g -C "$RP" revert --no-edit HEAD >/dev/null; g -C "$RP" revert --no-edit HEAD >/dev/null
g -C "$RP" checkout -q main; echo 1 > "$RP/k"; g -C "$RP" add k; g -C "$RP" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$RP" checkout -q br; g -C "$RP" rebase -q main; g -C "$RP" checkout -q main; g -C "$RP" merge -q --ff-only br
g -C "$RP" branch -qD br; _rwgone "$RP"
RP_P="$(g -C "$RP" rev-parse HEAD)"; RP_R="$(g -C "$RP" rev-parse HEAD^)"; RP_A="$(g -C "$RP" rev-parse HEAD~2)"
_rwcfg "$RP"
eq "fixture (reapply): x is in the tree" "true" "$(test -f "$RP/x" && echo true || echo false)"
eq "reapply: the reapply reverts the revert's copy; the revert and x are not measured — x withheld though live" \
   "revert||$RP_R|+unmeasured||$RP_P|+unmeasured||$RP_R|" "$(_rwcc "$RP" "$RP_P")+$(_rwcc "$RP" "$RP_R")+$(_rwcc "$RP" "$RP_A")"
eq "…card#5 is withheld" "8" "$(_rwq "$RP" --card-manifest)"

# BODY PATH, RANGE UNSET: the body is built under `COMMIT_ROWS="$(commit_rows …)"`, where errexit is off,
# so a die inside the search reaches rc 2 only through the explicit `|| exit 2` at the call. The same
# unset-range mutant as above, driven through the body instead of --classify-commits: it must stop at
# rc 2 with no body on stdout, never print a body that ships the copy.
mkdir -p "$T/rw-norange-body"
sed 's/^COMMIT_ROWS="\$(commit_rows "\$RANGE")"$/COMMIT_ROWS="$(unset RANGE; commit_rows "${BASE:+$BASE..}$HEAD_REF")"/' "$BIN" > "$T/rw-norange-body/release-pr-body"; chmod +x "$T/rw-norange-body/release-pr-body"
eq "fixture: the body-path copy differs from the tool by exactly that line" "1" "$(diff "$BIN" "$T/rw-norange-body/release-pr-body" | grep -c '^<')"
RW_NB_RC=0; RW_NB_OUT="$(cd "$RB" && "$T/rw-norange-body/release-pr-body" --version 0.2.0 --base v0.1.0 --head HEAD 2>"$T/rw-nb-err")" || RW_NB_RC=$?
eq "RANGE unset: the BODY path exits 2, names why, and prints no body" \
   "2|true|" "$RW_NB_RC|$(has "revert_scan needs RANGE" "$(cat "$T/rw-nb-err")")|$RW_NB_OUT"

# A GIT READ THAT FAILS IS NOT "NOTHING FOUND" (card#11662): a partial clone (--filter=blob:none) whose
# promisor is unreachable cannot read the blobs a patch-id needs, though every commit and subject still
# reads. The copy of a REWORDED original matches by change alone, so a swallowed `git diff` / `git log -p`
# failure read as "no copy" and shipped it at rc 0. Distinct file contents, so a blob really is missing.
PC="$T/pc-origin"; g init -q "$PC"
echo zero > "$PC/f"; g -C "$PC" add f; g -C "$PC" commit -qm "chore: init"; g -C "$PC" tag v0.1.0
g -C "$PC" checkout -qb br
echo xx > "$PC/x"; g -C "$PC" add x; g -C "$PC" commit -qm "feat: x DL-5 (card#5)"; g -C "$PC" revert --no-edit HEAD >/dev/null
g -C "$PC" checkout -q main; echo kk > "$PC/k"; g -C "$PC" add k; g -C "$PC" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$PC" checkout -q br
GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/reword/'" GIT_EDITOR="sed -i '1s/.*/feat: x, reworded DL-5 (card#5)/'" g -C "$PC" rebase -q -i main >/dev/null 2>&1
g -C "$PC" checkout -q main; g -C "$PC" merge -q --ff-only br; g -C "$PC" branch -qD br
g -C "$PC" config uploadpack.allowFilter true
PC_R="$(g -C "$PC" rev-parse HEAD)"; PC_A="$(g -C "$PC" rev-parse HEAD^)"
rm -rf "$T/pc"; g -c protocol.file.allow=always clone -q --no-local --filter=blob:none "file://$PC" "$T/pc" 2>/dev/null
g -C "$T/pc" config protocol.file.allow always; _rwcfg "$T/pc"
g -C "$T/pc" config remote.origin.url "file://$T/pc-nowhere"
eq "fixture (partial clone): every commit reads, a blob is missing, and the promisor is unreachable" \
   "true|true|false" "$(_rwreadable "$T/pc" "$PC_A")|$(test "$(g -C "$T/pc" rev-list --objects --missing=print --all 2>/dev/null | grep -c '^?')" -ge 1 && echo true || echo false)|$(g -C "$T/pc" fetch -q origin >/dev/null 2>&1 && echo true || echo false)"
PC_RC=0; PC_OUT="$(cd "$T/pc" && "$BIN" --classify-commits --base v0.1.0 --head HEAD 2>"$T/pc-err")" || PC_RC=$?
eq "partial clone, promisor down: --classify-commits exits 2 and classifies nothing as shipped" \
   "2|false" "$PC_RC|$(has "shipped"$'\037'"$PC_A" "$PC_OUT")"
PC_RC=0; PC_OUT="$(cd "$T/pc" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>"$T/pc-err")" || PC_RC=$?
eq "partial clone, promisor down: the BODY path exits 2 and prints no body" "2|" "$PC_RC|$PC_OUT"
PC_RC=0; PC_OUT="$(cd "$T/pc" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD --card-manifest 2>/dev/null)" || PC_RC=$?
eq "partial clone, promisor down: --card-manifest exits 2 and prints no card" "2|" "$PC_RC|$PC_OUT"
# CONTROL: the same clone with the promisor reachable again reads the blobs and withholds the copy.
g -C "$T/pc" config remote.origin.url "file://$PC"
eq "control (promisor reachable): the reworded copy is not measured, possibly taken back by the revert" \
   "0|unmeasured||$PC_R|" "$(cd "$T/pc" && "$BIN" --classify-commits --base v0.1.0 --head HEAD >"$T/pc-ok" 2>/dev/null; echo $?)|$(awk -v s="$PC_A" 'BEGIN { FS = "\037" } $2 == s { print $1 "|" $3 "|" $4 "|" $5 }' "$T/pc-ok")"

# ONE BODY, TWO REASONS: a PR branch reverts dev commit W (an ancestor line) and carries a picked
# revert of a topic commit whose copy C is on dev (a non-ancestor line), squashed under the picked
# revert's title. C is doubted as a copy of a rewritten commit, W as the squash case: each reason is
# the one that applies to it.
TR="$T/rw-two"; g init -q "$TR"
echo 0 > "$TR/f"; g -C "$TR" add f; g -C "$TR" commit -qm "chore: init"; g -C "$TR" tag v0.1.0
g -C "$TR" checkout -qb topic
echo 1 > "$TR/c"; g -C "$TR" add c; g -C "$TR" commit -qm "feat: c DL-7 (card#6)"; TR_C0="$(g -C "$TR" rev-parse HEAD)"
g -C "$TR" revert --no-edit HEAD >/dev/null; TR_R0="$(g -C "$TR" rev-parse HEAD)"
g -C "$TR" checkout -q main
echo 1 > "$TR/w"; g -C "$TR" add w; g -C "$TR" commit -qm "feat: w (card#11) (#30)"; TR_W="$(g -C "$TR" rev-parse HEAD)"
g -C "$TR" cherry-pick "$TR_C0" >/dev/null; TR_C="$(g -C "$TR" rev-parse HEAD)"
g -C "$TR" checkout -qb br; g -C "$TR" revert --no-edit "$TR_W" >/dev/null; g -C "$TR" cherry-pick "$TR_R0" >/dev/null
TR_MSG="$(g -C "$TR" log --reverse --format='* %s%n%n%b' main..br)"
g -C "$TR" checkout -q main; g -C "$TR" merge -q --squash br >/dev/null
g -C "$TR" commit -qm 'Revert "feat: c DL-7 (card#6)" (#40)' -m "$TR_MSG"; TR_S="$(g -C "$TR" rev-parse HEAD)"
g -C "$TR" branch -qD br topic; _rwgone "$TR"
_rwcfg "$TR"
eq "fixture (two reasons): the squash body names W (an ancestor) and the unreadable topic commit" \
   "true|true|false" "$(has "This reverts commit $TR_W" "$(g -C "$TR" log -1 --format=%b)")|$(has "This reverts commit $TR_C0" "$(g -C "$TR" log -1 --format=%b)")|$(_rwreadable "$TR" "$TR_C0")"
eq "two reasons: C and W are both not measured, possibly taken back by the squash" \
   "unmeasured||$TR_S|+unmeasured||$TR_S|" "$(_rwcc "$TR" "$TR_C")+$(_rwcc "$TR" "$TR_W")"
TR_OUT="$(cd "$TR" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>/dev/null)" || true
eq "…the body gives C the rewrite reason and W the squash reason" \
   "true|true" "$(has "$(_rwh "$TR" "$TR_C"), which $(_rwh "$TR" "$TR_S") may take back ($RW_WHY)" "$TR_OUT")|$(has "#30, which $(_rwh "$TR" "$TR_S") may take back (its body also reverts a commit only its PR branch had" "$TR_OUT")"

# NOTHING IN THE RANGE MATCHES: the copy of C was picked BEFORE the range, and only the revert after
# it. The revert's target is unreadable and no commit of the range has its subject or change, so the
# revert itself is NOT MEASURED — never an ordinary, shipping commit — and the body says why.
LO="$T/rw-lost"; g init -q "$LO"
echo 0 > "$LO/f"; g -C "$LO" add f; g -C "$LO" commit -qm "chore: init"
g -C "$LO" checkout -qb topic
echo 1 > "$LO/c"; g -C "$LO" add c; g -C "$LO" commit -qm "feat: c DL-7 (card#6)"; LO_C0="$(g -C "$LO" rev-parse HEAD)"
g -C "$LO" revert --no-edit HEAD >/dev/null; LO_R0="$(g -C "$LO" rev-parse HEAD)"
g -C "$LO" checkout -q main; echo 1 > "$LO/b"; g -C "$LO" add b; g -C "$LO" commit -qm "chore: base"
g -C "$LO" cherry-pick "$LO_C0" >/dev/null; g -C "$LO" tag v0.1.0
echo 1 > "$LO/k"; g -C "$LO" add k; g -C "$LO" commit -qm "fix: keep DL-6 (card#8) (#31)"
g -C "$LO" cherry-pick "$LO_R0" >/dev/null; g -C "$LO" commit -q --amend -m "$(g -C "$LO" log -1 --format=%s) (#40)" -m "$(g -C "$LO" log -1 --format=%b)"
LO_R="$(g -C "$LO" rev-parse HEAD)"
g -C "$LO" branch -qD topic; _rwgone "$LO"
_rwcfg "$LO"
eq "fixture (nothing matches): the picked revert's target is unreadable" "false" "$(_rwreadable "$LO" "$LO_C0")"
eq "nothing in the range matches: the revert is not measured, and credits no PR" "unmeasured|||" "$(_rwcc "$LO" "$LO_R")"
LO_OUT="$(cd "$LO" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>/dev/null)" || true
eq "…and the body names it as not measured, and why" \
   "true" "$(has "Not measured for a revert: $(_rwh "$LO" "$LO_R") (its \`This reverts commit\` line names $(g -C "$LO" log -1 --format=%b "$LO_R" | sed -nE 's/^This reverts commit ([0-9a-f]{7}).*/\1/p'), which is not in its history (a rebase or a cherry-pick rewrote it), and no commit before it in this range has the subject it quotes or the change it undoes)" "$LO_OUT")"

echo "== \`git revert -m 1\` of a merge from before the range is named by the merge's PR (card#11662) =="
# #451 named the commits of the merged side one by one, by short sha. The side `-m 1` takes back is
# the whole PR, so the line names the PR, with the refs of the side's commits. When another parent
# was kept (`-m 2`, the cell above) what was taken back is not that PR, so its commits are listed.
M1="$T/m1"; g init -q "$M1"
echo 0 > "$M1/f"; g -C "$M1" add f; g -C "$M1" commit -qm "chore: init"
g -C "$M1" checkout -qb s; echo 1 > "$M1/s"; g -C "$M1" add s; g -C "$M1" commit -qm "feat: s DL-8 (card#20) (#31)"
echo 3 > "$M1/s2"; g -C "$M1" add s2; g -C "$M1" commit -qm "feat: s2 (card#22)"
g -C "$M1" checkout -q main; echo 2 > "$M1/m"; g -C "$M1" add m; g -C "$M1" commit -qm "fix: m DL-9 (card#21) (#29)"
g -C "$M1" merge -q --no-ff s -m "Merge pull request #32 from acme/s"; g -C "$M1" tag v0.1.0
g -C "$M1" revert --no-edit -m 1 HEAD >/dev/null; M1_R="$(g -C "$M1" rev-parse --short HEAD)"
_rwcfg "$M1"
M1_OUT="$(cd "$M1" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD 2>/dev/null)" || true
eq "-m 1 from before the range: the body names the merge's PR #32 with its side's refs, not each side commit" \
   "Reverted by this range, shipped before it: #32 (DL-8, card#20, card#22), reverted by $M1_R." "$(printf '%s\n' "$M1_OUT" | grep '^Reverted' || true)"
eq "…and -m 2 (another parent kept) still lists the commit it took back, never the merge's PR" \
   "true|false" "$(has_line "Reverted by this range, shipped before it: #29 (DL-9, card#21), reverted by $MB_R." "$MB_OUT")|$(has "#32" "$(printf '%s\n' "$MB_OUT" | grep '^Reverted' || true)")"

echo "== a failed git read is fatal, never \"nothing found\": one fault per read on the revert paths (card#11662) =="
# A `git` on PATH that fails exactly the invocations whose argument string contains $FAULT, and runs the
# real git otherwise. Each row names ONE read in the classification or the body, drives a fixture that
# reaches it, and holds the run at rc 2 with nothing on stdout. Each row is first run WITHOUT the fault
# (the control), so a row cannot pass because the fixture never reached the read.
FS="$T/fault-shim"; mkdir -p "$FS"
cat > "$FS/git" <<'SHIM'
#!/usr/bin/env bash
if [ -n "${FAULT:-}" ]; then case " $* " in *"$FAULT"*) echo "fatal: injected fault" >&2; exit 128 ;; esac; fi
exec "$REAL_GIT" "$@"
SHIM
chmod +x "$FS/git"; REAL_GIT="$(command -v git)"; export REAL_GIT
_fault() { # <label> <fixture> <classify|body> <fault substring>
  local lab="$1" fx="$2" mode="$3" flt="$4" a ok="" bad="" rc_ok=0 rc_bad=0
  if [ "$mode" = classify ]; then a=(--classify-commits --base v0.1.0 --head HEAD); else a=(--version 0.2.0 --base v0.1.0 --head HEAD); fi
  ok="$(cd "$fx" && PATH="$FS:$PATH" FAULT="" "$BIN" "${a[@]}" 2>/dev/null)" || rc_ok=$?
  bad="$(cd "$fx" && PATH="$FS:$PATH" FAULT="$flt" "$BIN" "${a[@]}" 2>/dev/null)" || rc_bad=$?
  eq "$lab" "0|true|2|" "$rc_ok|$([ -n "$ok" ] && echo true || echo false)|$rc_bad|$bad"
}
_fault "fault: the commit stream of commit_rows (git log --topo-order)"           "$RB" classify "--topo-order"
_fault "fault: the row stream of commit_rows (git log --format=%H%x1f%s <range>)"  "$RB" classify "log --no-merges --format=%H%x1f%s v0.1.0..HEAD"
_fault "fault: merge-base --is-ancestor (a target would stop being one)"           "$RB" classify "merge-base --is-ancestor"
_fault "fault: rev-list --parents (a merge would read as a plain commit)"          "$RB" classify "rev-list --parents"
_fault "fault: the subject read of the scanned commit"                             "$RB" classify "log -1 --format=%s"
_fault "fault: git diff of the change a revert undoes"                             "$RR" classify "diff --no-color"
_fault "fault: git patch-id"                                                       "$RR" classify "patch-id"
_fault "fault: git log -p over the range (the copies' changes)"                    "$RR" classify "log --no-merges --no-color --no-ext-diff --no-renames -p"
_fault "fault: rev-list of a reverted merge's side"                                "$MX" classify "rev-list --no-merges"
_fault "fault: the body path's range listing (reverted_lines)"                     "$RB" body     "rev-list v0.1.0..HEAD"
_fault "fault: the body path's read of a commit's body"                            "$RB" body     "log -1 --format=%b"
_fault "fault: the body path's short sha"                                          "$RB" body     "--short"
_fault "fault: the body path's first-parent walk"                                  "$RB" body     "--first-parent"
_fault "fault: the body path's reverted-merge side from before the range"          "$M1" body     "--no-merges --reverse"
# A read that can only make a commit LESS shipped is fail-closed already: the shallow-repository probe
# answers `unknown` on failure, which is read as shallow, so the revert is not measured.
FC_OUT="$(cd "$RB" && PATH="$FS:$PATH" FAULT="--is-shallow-repository" "$BIN" --classify-commits --base v0.1.0 --head HEAD 2>/dev/null | awk 'BEGIN { FS = "\037" } $1 == "shipped" && $5 ~ /feat: x/ { print "shipped" }')"
eq "fault: the shallow probe fails closed — the reverted copy is never shipped" "" "$FC_OUT"

echo "== a title that ends in half a character hides no commit from the body =="
# RED when: one of the reads of titles runs in a UTF-8 locale, where `read` then takes the line break too.
# Oldest first: Z (#11), from before the range, a half title that names DL-8, W (#21), Z reverted, W reverted,
# K (#23). `tail` ends there; `main` merges a branch that holds #31. Above each of these but V is a half title,
# which is listed right before it and must not hide it; the DL-8 one is the last line that is read.
HT="$T/half"; g init -q "$HT"
_htc() { echo "$1" >> "$HT/$1"; g -C "$HT" add "$1"; g -C "$HT" commit -qm "$2"; }
# _half: the last commit, its `@@` made the first of three bytes. `git commit` would repair such a message.
_half() { g -C "$HT" reset -q --hard "$(g -C "$HT" cat-file commit HEAD | LC_ALL=C sed $'s/@@/\342/' | g -C "$HT" hash-object -t commit -w --stdin)"; }
_htc z "feat: z DL-2 (#11)"; HT_Z="$(g -C "$HT" rev-parse HEAD)"; g -C "$HT" tag v0.1.0; _htc o "docs: o DL-8 @@"; _half
_htc w "feat: w DL-5 (#21)"; HT_W="$(g -C "$HT" rev-parse HEAD)"; _htc a "docs: a @@"; _half
g -C "$HT" revert --no-edit "$HT_Z" >/dev/null; HT_RZ="$(g -C "$HT" rev-parse --short HEAD)"; _htc b "docs: b @@"; _half
g -C "$HT" revert --no-edit "$HT_W" >/dev/null; HT_V="$(g -C "$HT" rev-parse --short HEAD)"; _htc k "fix: k DL-6 (#23)"
g -C "$HT" checkout -q -b train; _htc p "fix: p DL-7 (#31)"; _htc q "docs: q @@"; _half
g -C "$HT" checkout -q main; g -C "$HT" merge -q --no-ff -m "Merge branch train" train
g -C "$HT" checkout -q -b tail HEAD~1; _htc y "docs: y @@"; _half
echo '{"tag_format": "v{{version}}","ref_token_regex":"DL-[0-9]+"}' > "$HT/.release-pr.json"
_ht() { (cd "$HT" && LC_ALL=C.UTF-8 RELEASE_PR_REVIEW_VERIFIER=off "$BIN" --version 0.2.0 --base v0.1.0 "$@" 2>/dev/null); }
HT_OUT="$(_ht --head tail)" || true
eq "the change before such a title has its row, its decision number and its place in the review count" "true|DL-6 DL-8|true" \
   "$(has '- **#23** (`DL-6`) fix: k DL-6' "$HT_OUT")|$(_ht --head tail --manifest | paste -sd' ' -)|$(has "any of the 8 bundled changes" "$HT_OUT")"
eq "…and a reverted one before such a title is named as reverted" "true" \
   "$(has "Reverted in this range, so not shipped by it: #21 (DL-5), reverted by $HT_V." "$HT_OUT")"
eq "…whether it is in the range or shipped before it" "true" \
   "$(has "Reverted by this range, shipped before it: #11 (DL-2), reverted by $HT_RZ." "$HT_OUT")"
eq "…and so has one inside a merge" "true" "$(has '- **#31** (`DL-7`) fix: p DL-7' "$(_ht --head main)")"

_summary "release-pr-body-revert-selftest"
