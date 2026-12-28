#!/usr/bin/env bash
# selftest-parts-selftest.sh — the parts of `_selftest-prelude.sh`: checks that run at the same time
# still all count, in the order of the file, and a part that stops early fails the run.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch

mkdir "$TMP/bin" "$TMP/scratch"
printf '#!/usr/bin/env bash\necho "$PROCESSORS"\n' > "$TMP/bin/getconf"
chmod +x "$TMP/bin/getconf"

# run <processors> — run the selftest given on stdin as on a host with that many processors. Its own
# scratch dir is $dir. Sets rc, out, and left: what it left behind in its TMPDIR.
run() {
    { printf 'set -euo pipefail\nsource "%s/_selftest-prelude.sh"\n_mktmp_scratch; dir="$TMP"\n' "$HERE"; cat; } > "$TMP/fixture.sh"
    rc=0
    out="$(PROCESSORS="$1" PATH="$TMP/bin:$PATH" TMPDIR="$TMP/scratch" bash "$TMP/fixture.sh" 2>&1)" || rc=$?
    left="$(ls -A "$TMP/scratch")"
}

echo "== parts run beside each other, apart from each other, and are printed in the order of the file =="
# The first part waits for the second, so it can only pass, and end last, when both run at once.
run 4 <<'EOF'
shared=file
_part_new one; ( _part_begin
for _ in {1..300}; do [[ ! -e "$dir/two" ]] || break; sleep 0.1; done
eq "one: two runs beside it" true "$([[ -e "$dir/two" ]] && echo true || echo false)"
shared=one
_part_end ) &>"$PART_LOG" &
_part_new two; ( _part_begin
eq "two: has what the file set before it" file "$shared"
eq "two: has a scratch dir of its own" false "$([[ "$TMP" == "$dir" ]] && echo true || echo false)"
trap - EXIT
: > "$dir/two"
_part_end ) &>"$PART_LOG" &
wait
eq "file: does not have what a part set" file "$shared"
_summary fixture
EOF
eq "all checks pass → rc 0" "0" "$rc"
eq "…every check is printed, the parts in the order of the file" "  ok   file: does not have what a part set
  ok   one: two runs beside it
  ok   two: has what the file set before it
  ok   two: has a scratch dir of its own
fixture: all checks passed" "$out"
eq "…and no scratch dir is left" "" "$left"

echo "== a failure in a part fails the run =="
run 4 <<'EOF'
_part_new one; ( _part_begin
bad "one: first"; bad "one: second"
_part_end ) &>"$PART_LOG" &
_part_new two; ( _part_begin
ok "two: passes"
_part_end ) &>"$PART_LOG" &
bad "file: third"
_summary fixture
EOF
eq "rc 1, with the failures of the parts and of the file added up" "1|true" "$rc|$(has 'fixture: 3 check(s) FAILED' "$out")"

echo "== a part that stops before its end fails the run =="
for stop in false 'exit 0' '_need -r /no-such-file'; do
    run 4 <<EOF
_part_new "the short one"; ( _part_begin
ok "before"
$stop
bad "never reached"
_part_end ) &>"\$PART_LOG" &
_summary fixture
EOF
    eq "stopped by '$stop' → rc 1, by name, with what it printed" "1|true|true|false" \
       "$rc|$(has "the part 'the short one' stopped before its end" "$out")|$(has 'ok   before' "$out")|$(has 'never reached' "$out")"
done

echo "== at most half the processors, and at most four, are used =="
for want in 1:1 2:1 4:2 32:4; do
    run "${want%:*}" <<'EOF'
for n in {1..6}; do
    _part_new "$n"; ( _part_begin
    : > "$dir/running.$n"; sleep 0.3
    ls "$dir" | grep -c '^running' >> "$dir/seen"
    rm "$dir/running.$n"
    _part_end ) &>"$PART_LOG" &
done
wait
sort -n "$dir/seen" | tail -1
EOF
    eq "${want%:*} processor(s) → never more than ${want#*:} at a time" "true" "$([[ "$out" -ge 1 && "$out" -le "${want#*:}" ]] && echo true || echo false)"
done

_summary "selftest-parts-selftest"
