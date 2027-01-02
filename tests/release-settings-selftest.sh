#!/usr/bin/env bash
# release-settings-selftest.sh — mistakes in `.release-pr.json` end with a message, and a version_regex
# that matches text around the number still names the version. Real fixture repos, no network.
#
# `promote-released-cards` has the same rules for the keys it reads; promote-ref-canon-selftest.sh
# drives those, and its `--dls` list. mirror-pair-parity-selftest.sh compares the tools' pattern rules.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_release-pr-body-lib.sh"
RAC="$HERE/../bin/release-artifacts-check"
RTC="$HERE/../bin/release-tag-check"
_need -x "$RAC"
_need -x "$RTC"

# ── release-pr-body: one commit after v0.1.0 ─────────────────────────────────────────────────────
B="$T/body"; g init -q "$B"
echo one > "$B/f"; g -C "$B" add f; g -C "$B" commit -qm "chore: init"; g -C "$B" tag v0.1.0
echo two > "$B/f"; g -C "$B" commit -qam "feat: work (#3) DL-2 card#7"
GOOD='{"tag_format":"v{{version}}","ref_token_regex":"DL-[0-9]+","card_token_regex":"card#[0-9]+",
  "artifacts":["VERSION → {{version}}"],"promote":{"board_id":12}}'
# body <settings> [<args>] — one run over that commit. Sets RC, OUT, ERR.
body() {
  printf '%s' "$1" > "$B/.release-pr.json"; shift
  RC=0; OUT="$( (cd "$B" && "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD "$@") 2>"$T/err" )" || RC=$?
  ERR="$(cat "$T/err")"
}
# with <jq edit> — the good settings with one edit.
with() { jq -c "$1" <<<"$GOOD"; }
# refused <label> <words in the message> — the last run said why, on stderr only.
refused() {
  eq "$1 → rc 2"                     "2"    "$RC"
  eq "…saying why"                   "true" "$(has "$2" "$ERR")"
  eq "…and printing nothing else"    ""     "$OUT"
}

echo "== release-pr-body: control — the good settings give a body =="
body "$GOOD"
eq "rc 0"                            "0"    "$RC"
eq "…with both lists"                "true|true" "$(has 'shipped-refs=DL-2 ' "$OUT")|$(has 'shipped-cards=7 ' "$OUT")"
eq "…and the checklist"              "true" "$(has '- [ ] VERSION → 0.2.0' "$OUT")"

echo "== release-pr-body: a file that is not one JSON object is refused =="
body '{"tag_format":"v{{version}}",}'
refused "a trailing comma"           "release-pr-body: cannot use .release-pr.json: it is not valid JSON"
eq "…with jq's own reason"           "true" "$(has 'jq: ' "$ERR")"
for bad in '' '[]' 'null' "$GOOD $GOOD"; do
  body "$bad"
  refused "settings [${bad:0:12}]"   "release-pr-body: cannot use .release-pr.json: it must hold exactly one JSON object"
done

echo "== release-pr-body: a value of the wrong type is refused by name =="
for key in main_branch dev_branch version_file version_regex version_extract_cmd tag_format ref_token_regex card_token_regex; do
  body "$(with ".$key = [\"x\"]")"
  refused "$key as a list"           "$key must be a string, not array"
done
body "$(with '.promote = "x"')";            refused "promote as text"          "promote must be an object"
body "$(with '.promote.board_id = [12]')";  refused "board_id as a list"       "promote.board_id must be a number"
for bad in '"VERSION"' '{"a":1}' 'false' '["VERSION", 5]' '[null]'; do
  body "$(with ".artifacts = $bad")";       refused "artifacts $bad"           "artifacts must be a list of strings"
done
body "$(with '.main_branch = 5 | .artifacts = 5')"
eq "two mistakes are both named"     "true|true" "$(has 'main_branch must be' "$ERR")|$(has 'artifacts must be' "$ERR")"
for query in "--tag" "--manifest" "--card-manifest"; do
  body "$(with '.artifacts = 5')" "$query"; refused "$query"                   "artifacts must be a list of strings"
done

echo "== release-pr-body: a pattern that grep cannot use is refused, not read as no match =="
for key in ref_token_regex card_token_regex; do
  for bad in 'DL-(' '[0-9' '-[0-9]+'; do
    body "$(with ".$key = \"$bad\"")"
    refused "$key '$bad'"            "$key in .release-pr.json is '$bad', which grep -E cannot use (grep: "
  done
  body "$(with ".$key = \"  \"")";   refused "$key of spaces"                  "$key in .release-pr.json is only whitespace"
  body "$(with ".$key = \"DL-(\"")" --manifest; refused "$key 'DL-(' under --manifest" "$key in .release-pr.json"
done

echo "== release-pr-body: control — absent, empty and false values are still not set =="
for value in null false '""'; do
  body "$(with ".ref_token_regex = $value | .main_branch = $value | .version_file = $value | .promote.board_id = $value")"
  eq "keys set to $value → rc 0"     "0"    "$RC"
  eq "…with the card list only"      "false|true" "$(has 'shipped-refs=' "$OUT")|$(has 'shipped-cards=7 ' "$OUT")"
done
body "$(with 'del(.artifacts, .promote)')"
eq "no artifacts and no promote → rc 0" "0" "$RC"
body "$(with '.promote.board_id = "12" | ._comment = ["x"]')"
eq "board_id as text, and a key no tool reads → rc 0" "0" "$RC"
body "$(with '.ref_token_regex = "XX-[0-9]+"')"
eq "a valid pattern that matches nothing → rc 0"      "0" "$RC"

# ── release-artifacts-check: the version stands inside a code file ───────────────────────────────
A="$T/context"; REMOTE="$T/remote.git"; g init -q "$A"; g init -q --bare "$REMOTE"
# settings <version_regex> — written to the fixture, with a member of each kind that is compared.
settings() {
  jq -n --arg re "$1" '{version_file:"app.php", version_regex:$re, tag_format:"v{{version}}",
    artifacts:["app.php → {{version}}", "CHANGELOG.md → [{{version}}] section", "v{{version}}.json", "NOTES.md row"]}' > "$A/.release-pr.json"
}
# release <version text> <version number> — one commit that moves every member, also when its version
# was released before.
MOVES=0
release() {
  MOVES=$((MOVES + 1))
  printf "<?php return [\n  'name' => 'x',\n  'version' => '%s',\n];\n" "$1" > "$A/app.php"
  printf '## [%s]\n%s\n' "$2" "$MOVES" > "$A/CHANGELOG.md"; printf 'row %s, %s\n' "$2" "$MOVES" > "$A/NOTES.md"; echo "$MOVES" > "$A/v$2.json"
  g -C "$A" add -A; g -C "$A" commit -qm "release: $1"
}
# check <base> <head> [<args>] — sets RC and OUT (both streams).
check() { local b="$1" h="$2"; shift 2; RC=0; OUT="$( (cd "$A" && "$RAC" --base "$b" --head "$h" "$@") 2>&1 )" || RC=$?; }

echo "== release-artifacts-check: a version_regex with text around the number =="
settings "'version' => '[0-9.]+'"
release 0.42.0 0.42.0; OLD="$(g -C "$A" rev-parse HEAD)"
release 0.43.0 0.43.0; NEW="$(g -C "$A" rev-parse HEAD)"
check "$OLD" "$NEW" --classify-only
eq "the release is named by its number"        "0|release 0.43.0"     "$RC|$OUT"
check "$NEW" "$NEW" --classify-only
eq "no release, named by its number too"       "0|not-release 0.43.0" "$RC|$OUT"
check "$OLD" "$NEW"
eq "a correct release passes"                  "0"    "$RC"
eq "…with every member compared to the number" "true" "$(has 'all 4 declared artifact member(s) moved and agree with 0.43.0' "$OUT")"
release 0.44.0 9.9.9
check "$NEW" HEAD
eq "control: members of another version fail"  "1"    "$RC"
eq "…and the message names the number"         "true" "$(has "no line beginning '## [0.44.0]'" "$OUT")"

echo "== release-tag-check waits for the tag of that number =="
g -C "$A" tag v0.43.0 "$NEW"; g -C "$A" remote add origin "$REMOTE"; g -C "$A" push -q origin v0.43.0
RC=0; OUT="$( (cd "$A" && "$RTC" --before "$OLD" --after "$NEW" --remote "$REMOTE" --timeout 0 --interval 1) 2>&1 )" || RC=$?
eq "the tagged release passes"                 "0"    "$RC"
eq "…and v0.43.0 is the tag it looked for"     "true" "$(has 'v0.43.0' "$OUT")"

echo "== release-artifacts-check: a match without exactly one version number =="
# <version_regex> <old text> <new text> — a release whose match is not one version number.
while IFS='|' read -r re old new; do
  settings "$re"; release "$old" 1.0.0; from="$(g -C "$A" rev-parse HEAD)"; release "$new" 2.0.0
  check "$from" HEAD --classify-only
  eq "[$new] → rc 2"                           "2"    "$RC"
  eq "…naming the setting and the match"       "true|true" "$(has 'version_regex' "$OUT")|$(has "$new" "$OUT")"
  # version_regex is read from the fork point, so a refusal here would also stop the PR that corrects it.
  check HEAD HEAD
  eq "…but a PR that is no release passes"     "0"    "$RC"
done <<'ROWS'
'version' => '[^']+'|1.0.0 of 2024|2.0.0 of 2025
'version' => '[^']+'|one|two
'version' => '[^']+'|1.0.0rc1|2.0.0rc1
'version' => '[^']+'|1.0.0.0.0.1|2.0.0.0.0.1
ROWS
while IFS='|' read -r new want; do
  settings "'version' => '[^']+'"; release 1.0.0 1.0.0; from="$(g -C "$A" rev-parse HEAD)"; release "$new" "$want"
  check "$from" HEAD
  eq "[$new] is version $want"                 "0|true" "$RC|$(has "agree with $want" "$OUT")"
done <<'ROWS'
v2.0.0|2.0.0
2.0.0-rc.1|2.0.0-rc.1
2.0.0 (2.0.0)|2.0.0
7|7
ROWS

echo "== release-artifacts-check: a member whose content cannot be read =="
settings "'version' => '[0-9.]+'"
release 3.0.0 3.0.0; from="$(g -C "$A" rev-parse HEAD)"; release 3.1.0 3.1.0
blob="$(g -C "$A" rev-parse HEAD:NOTES.md)"; object="$A/.git/objects/${blob:0:2}/${blob:2}"
_need -r "$object"; mv "$object" "$T/blob"
check "$from" HEAD
eq "rc 2"                                      "2"    "$RC"
eq "…saying that it could not be read"         "true" "$(has "cannot read 'NOTES.md' at HEAD" "$OUT")"
eq "…with git's own reason"                    "true" "$(has 'fatal: ' "$OUT")"
eq "…and not that the version is missing"      "false" "$(has 'does not contain the version' "$OUT")"
mv "$T/blob" "$object"
check "$from" HEAD
eq "control: readable again → rc 0"            "0"    "$RC"

_summary release-settings-selftest
