#!/usr/bin/env bash
# pin-check-selftest.sh — `bin/pin-check` and the `pin-check` action, over PIN files built here.
# Every failing case starts from the PIN that the control passes and changes one thing.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
TOOL="$HERE/../bin/pin-check"
_need -x "$TOOL"
_mktmp_scratch
cd "$TMP"

# check <args...> — run the tool; sets RC and OUT (stdout and stderr together).
check() { RC=0; OUT="$("$TOOL" "$@" 2>&1)" || RC=$?; }

# fixture — a fresh good/ with two files (one in a subdirectory) and the PIN that matches them.
fixture() {
  rm -rf good
  mkdir -p good/sub
  echo one > good/a.sh
  echo two > good/sub/b.txt
  A="$(sha256sum < good/a.sh)"; A="${A%% *}"
  B="$(sha256sum < good/sub/b.txt)"; B="${B%% *}"
  printf '# comment\n\nversion 1.2.3\nsha256  %s  a.sh\nsha256  %s  sub/b.txt\n' "$A" "$B" > good/PIN
}

# refused <label> <message> [<number of failures>] — good/PIN fails with this message, and with
# nothing beside the failures that the case is about.
refused() {
  check good/PIN
  eq "$1: rc 1" 1 "$RC"
  eq "$1: says why" true "$(has "$2" "$OUT")"
  eq "$1: number of failures" "${3:-1}" "$(_n_lines "$OUT")"
  fixture
}

echo "== control =="
fixture
check good/PIN
eq "a matching PIN passes" 0 "$RC"
eq "…and says how many files matched which version" "good/PIN: 2 file(s) match version 1.2.3" "$OUT"
printf '%s' "$(cat good/PIN)" > good/PIN
check good/PIN
eq "the last line counts without a final newline" "good/PIN: 2 file(s) match version 1.2.3" "$OUT"
fixture

echo "== the files =="
echo One > good/a.sh
refused "one byte changed" "'good/a.sh' does not match: recorded $A, found "
rm good/a.sh
refused "file deleted" "'good/a.sh' is missing or not a regular file"
rm good/a.sh; mkdir good/a.sh
refused "directory in its place" "'good/a.sh' is missing or not a regular file"
mv good/a.sh same-bytes; ln -s ../same-bytes good/a.sh
refused "symlink to the same bytes" "'good/a.sh' is a symlink"
echo One > good/a.sh; echo Two > good/sub/b.txt
refused "two files changed are both reported" "'good/sub/b.txt' does not match" 2

mkdir failing; printf '#!/bin/sh\nexit 1\n' > failing/sha256sum; chmod +x failing/sha256sum
real_path="$PATH"; PATH="$TMP/failing:$PATH"
check good/PIN
PATH="$real_path"
eq "no checksum can be computed: rc 1" 1 "$RC"
eq "…the first file is named" true "$(has "cannot compute the checksum of 'good/a.sh'" "$OUT")"
eq "…and so is the next one" true "$(has "cannot compute the checksum of 'good/sub/b.txt'" "$OUT")"

echo "== the PIN =="
rm good/PIN
refused "PIN missing" "PIN 'good/PIN' is missing"
sed -i '/^sha256/d' good/PIN
refused "no sha256 line" "has no 'sha256' line"
sed -i '/^version/d' good/PIN
refused "no version line" "has 0 'version' lines"
echo 'version 1.2.4' >> good/PIN
refused "two version lines" "has 2 'version' lines"
sed -i 's/^version.*/version 1.2/' good/PIN
refused "malformed version" "line 3: expected 'version X.Y.Z'"
sed -i "s/$A/${A%?}/" good/PIN
refused "short digest" "line 4: expected 'sha256"
echo 'md5 abc a.sh' >> good/PIN
refused "unknown line" "line 6: not a comment"
sed -i '4s/$/\r/' good/PIN
refused "CRLF line" "line 4: expected 'sha256"
echo "sha256  $A  a.sh" >> good/PIN
refused "same path twice" "line 6: 'a.sh' is listed twice"
cp good/a.sh outside.sh
echo "sha256  $A  ../outside.sh" >> good/PIN
refused "path with .." "'../outside.sh' is not inside the PIN's directory"
echo "sha256  $A  $TMP/outside.sh" >> good/PIN
refused "absolute path" "'$TMP/outside.sh' is not inside the PIN's directory"

echo "== the arguments =="
check
eq "no PIN given is rc 2" 2 "$RC"
eq "…and says so" true "$(has 'no PIN file given' "$OUT")"
for order in "good/PIN absent/PIN" "absent/PIN good/PIN"; do
  read -ra pins <<< "$order"
  check "${pins[@]}"
  eq "$order: rc 1" 1 "$RC"
  eq "$order: the good PIN is still checked" true "$(has 'good/PIN: 2 file(s) match' "$OUT")"
done

echo "== the action's own run step =="
# action <pins> — run the shipped step with this input; sets RC and OUT.
action() { RC=0; OUT="$("$HERE/_composite-step-run.sh" "$HERE/../pin-check" --input pins="$1" 2>&1)" || RC=$?; }
cp -r good second
action $'good/PIN\nsecond/PIN\n'
eq "two matching PINs pass" 0 "$RC"
eq "…and both were checked" $'good/PIN: 2 file(s) match version 1.2.3\nsecond/PIN: 2 file(s) match version 1.2.3' "$OUT"
echo One > second/a.sh
action $'good/PIN\nsecond/PIN\n'
eq "a changed file under the second PIN fails the step" 1 "$RC"
eq "…and is named" true "$(has "'second/a.sh' does not match" "$OUT")"
action ""
eq "a blank input is rc 2" 2 "$RC"

_summary "pin-check-selftest"
