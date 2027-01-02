#!/usr/bin/env bash
# kbcard-twin-selftest.sh — the twin check: `kbcard create-card` refuses a card whose title shares
# enough distinctive words with a live card's title, on its own board or on a board the board env's
# KB_TWIN_BOARDS names, unless --not-duplicate-of names every such card (README.md § The twin
# check, which owns the rule and the matching algorithm).
#
# Three parts:
#   1. the predicate, sourced: _kbc_twin_score over invented titles, at and across each threshold,
#      with controls showing the stop list, the token length and the thresholds are read from the
#      rule file rather than assumed;
#   2. a second reader, in Perl, written from the README section, which must agree with kbcard on
#      every pair of a fixed corpus; and README must name exactly the keys the twin section holds;
#   3. create-card as a PROCESS against a faked kanban: the refusal, the override, the second board,
#      the read failures, an unusable rule file, and a mutant control showing the refusal is the check's.
# Every title here is invented. The toolkit is public; real board titles stay out of it.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kb-api-stub.sh"
BIN="$HERE/../bin/kbcard"
RULES="$HERE/../bin/_card-text-rules.json"
README="$HERE/../README.md"
_need -r "$BIN"
_need -r "$RULES"
_need -r "$README"
# shellcheck source=/dev/null
source "$BIN"   # main-guarded — defines _kbc_twin_score without running

_mktmp_scratch --home
TWIN_RULE="$(jq -c '.twin' "$RULES")"

# card <id> <stage> <title> — one card row as the board search returns it.
card() { jq -cn --argjson id "$1" --argjson s "$2" --arg n "$3" '{id: $id, workflow_stage_id: $s, name: $n}'; }

# twin <rule-json> <new title> <old title> — "true" when the scorer lists the old card for the new one.
twin() {
    local rows
    rows="$(printf '[%s]' "$(card 1 48 "$3")" | _kbc_twin_score "$2" "$1")"
    [[ -n "$rows" ]] && echo true || echo false
}

# ---------------------------------------------------------------------------
echo "== the predicate: tokens, the stop list and both thresholds come from the rule file =="
eq "the shipped rule file has a twin section" "object" "$(jq -r '.twin | type' "$RULES")"

eq "reworded title, five words shared of eight → twin" "true" \
   "$(twin "$TWIN_RULE" "Sandbox host weekly security scan keeps failing" "Weekly security scan fails on the sandbox host")"
eq "case and punctuation do not matter" "true" \
   "$(twin "$TWIN_RULE" "ALPHA-Bravo, charlie!" "alpha bravo charlie")"
# Exactly at both thresholds: 3 shared, 10 in the union, 3/10 = the share the shipped file sets.
AT_A="alpha bravo charlie delta foxtrot hotel"
AT_B="alpha bravo charlie india juliet kilo lima"
eq "3 shared of a 10-word union (exactly at both thresholds) → twin" "true" "$(twin "$TWIN_RULE" "$AT_A" "$AT_B")"
eq "3 shared of an 11-word union (share just under) → not a twin" "false" "$(twin "$TWIN_RULE" "$AT_A" "$AT_B mike")"
eq "2 shared of a 3-word union (share high, count under) → not a twin" "false" \
   "$(twin "$TWIN_RULE" "alpha bravo" "alpha bravo charlie")"
eq "an unrelated title → not a twin" "false" \
   "$(twin "$TWIN_RULE" "Rotate the release signing key" "Weekly security scan fails on the sandbox host")"

# The stop list is applied: these two share only 'alpha bravo' once the stop words are out.
SW_A="alpha bravo should would"
SW_B="alpha bravo should would charlie"
eq "stop words are not counted → not a twin" "false" "$(twin "$TWIN_RULE" "$SW_A" "$SW_B")"
eq "  control: with an empty stop list the same pair IS a twin" "true" \
   "$(twin "$(jq -c '.stop_words = []' <<<"$TWIN_RULE")" "$SW_A" "$SW_B")"
# Short tokens are dropped: 'api cli sdk' are under the shipped minimum length.
ST_A="alpha bravo api cli sdk"
eq "words under the minimum length are not counted → not a twin" "false" "$(twin "$TWIN_RULE" "$ST_A" "$ST_A")"
eq "  control: with min_token_length 3 the same pair IS a twin" "true" \
   "$(twin "$(jq -c '.min_token_length = 3' <<<"$TWIN_RULE")" "$ST_A" "$ST_A")"
eq "  control: min_shared out of reach → the at-threshold pair is not a twin" "false" \
   "$(twin "$(jq -c '.min_shared = 1000' <<<"$TWIN_RULE")" "$AT_A" "$AT_B")"
eq "  control: min_share_of_union raised to 0.31 → the at-threshold pair is not a twin" "false" \
   "$(twin "$(jq -c '.min_share_of_union = 0.31' <<<"$TWIN_RULE")" "$AT_A" "$AT_B")"

echo "-- the scorer's rows --"
# Neither the input order nor the id order is the expected order: 9 shares the most words, 5 and 7 tie.
SCORE_IN="[$(card 7 51 "Sandbox weekly security scan, again"),$(card 8 50 "alpha bravo"),$(card 9 48 "Weekly security scan fails on the sandbox host"),$(card 5 48 "Weekly sandbox security scan")]"
rows="$(_kbc_twin_score "Sandbox host weekly security scan keeps failing" "$TWIN_RULE" <<<"$SCORE_IN")"
eq "every twin is listed, most shared words first, then by id, each as id, stage, title" \
   $'9\x1f48\x1fWeekly security scan fails on the sandbox host\n5\x1f48\x1fWeekly sandbox security scan\n7\x1f51\x1fSandbox weekly security scan, again' "$rows"
eq "a title with a newline is listed on one row" "1" \
   "$(_kbc_twin_score "alpha bravo charlie" "$TWIN_RULE" <<<"[$(card 3 48 $'alpha bravo\ncharlie')]" | wc -l | tr -d ' ')"
# The fields are split on the US byte; one inside a title must not look like a fourth.
eq "every control character in a title is listed as ?, and the three fields stay apart" \
   $'3\x1f48\x1falpha?[2K?[1A bravo? ?[1A charlie? ?' \
   "$(_kbc_twin_score "alpha bravo charlie" "$TWIN_RULE" <<<"[$(card 3 48 $'alpha\e[2K\e[1A bravo\x7f \xc2\x9b[1A charlie\x1f \a')]")"
PLAIN_TITLE=$'alpha bravo charlie: café, naïve, 日本, 👩‍💻 ✅ “quoted” –\xc2\xa0ok'
eq "accented letters, emoji and other non-ASCII text are listed unchanged" $'3\x1f48\x1f'"$PLAIN_TITLE" \
   "$(_kbc_twin_score "alpha bravo charlie" "$TWIN_RULE" <<<"[$(card 3 48 "$PLAIN_TITLE")]")"
eq "a tab and a line break in a title are listed as a space" $'3\x1f48\x1falpha bravo charlie' \
   "$(_kbc_twin_score "alpha bravo charlie" "$TWIN_RULE" <<<"[$(card 3 48 $'alpha\tbravo\ncharlie')]")"
eq "an empty board lists nothing" "" "$(_kbc_twin_score "alpha bravo charlie" "$TWIN_RULE" <<<'[]')"

# ---------------------------------------------------------------------------
echo "== a second reader, written from README.md § The twin check, agrees with kbcard =="
_need -x "$(command -v perl || echo /no-perl-on-PATH)" perl
# README must name exactly the keys the section holds, so the algorithm it states covers the file.
_readme_twin() { awk '/^### The twin check/{on=1; next} on && /^##/{exit} on' "$README"; }
_rd_keys() { _readme_twin | grep -o '^- \*\*`[a-z_]*`\*\*' | sed 's/[-*` ]//g' | sort; }
eq "README § The twin check names exactly the twin section's keys" \
   "$(jq -r '.twin | keys[]' "$RULES" | sort | tr '\n' ' ')" "$(_rd_keys | tr '\n' ' ')"
cat > "$TMP/twin-reader.pl" <<'PERL'
use strict; use warnings; use JSON::PP;
# A second reader of the rule file's twin section, written from README.md § The twin check.
# Usage: twin-reader.pl <rules> <corpus>; each corpus line is `new<TAB>old`; prints one verdict per line.
my $R = do { local $/; open my $fh, '<', $ARGV[0] or die "rules: $!"; decode_json(<$fh>) }->{twin};
my %stop = map { $_ => 1 } @{ $R->{stop_words} };
sub toks {
    (my $t = $_[0]) =~ tr/A-Z/a-z/;
    my $re = qr/(?aa:$R->{token_ere})/;
    my %s = map { $_ => 1 } grep { length($_) >= $R->{min_token_length} && !$stop{$_} } ($t =~ /$re/g);
    return \%s;
}
open my $c, '<', $ARGV[1] or die "corpus: $!";
while (my $line = <$c>) {
    chomp $line; my ($a, $b) = split /\t/, $line, 2;
    my ($ta, $tb) = (toks($a), toks($b));
    my $shared = grep { $tb->{$_} } keys %$ta;
    my %u = (%$ta, %$tb); my $union = keys %u;
    print(($shared >= $R->{min_shared} && $union && $shared / $union >= $R->{min_share_of_union}) ? "true\n" : "false\n");
}
PERL
{
    printf '%s\t%s\n' "Sandbox host weekly security scan keeps failing" "Weekly security scan fails on the sandbox host"
    printf '%s\t%s\n' "$AT_A" "$AT_B"
    printf '%s\t%s\n' "$AT_A" "$AT_B mike"
    printf '%s\t%s\n' "$SW_A" "$SW_B"
    printf '%s\t%s\n' "$ST_A" "$ST_A"
    printf '%s\t%s\n' "Export the nightly report as a spreadsheet" "Nightly report export to spreadsheet fails"
    printf '%s\t%s\n' "Café menu prices are wrong on the tablet" "Tablet menu prices wrong at the café"
    printf '%s\t%s\n' "The release notes omit the upgrade steps" "Release notes should list upgrade steps"
    printf '%s\t%s\n' "Login page times out behind the proxy" "Rotate the release signing key"
    printf '%s\t%s\n' "Wire 2048-bit keys into the 2fa enrolment flow" "2fa enrolment flow rejects 2048-bit keys"
} > "$TMP/twin-corpus.txt"
# kbcard's verdicts on the same corpus, through the scorer under test.
_kb_verdicts() {
    local rule="$1" a b
    while IFS=$'\t' read -r a b; do twin "$rule" "$a" "$b"; done < "$TMP/twin-corpus.txt"
}
_pl="$(perl "$TMP/twin-reader.pl" "$RULES" "$TMP/twin-corpus.txt" 2>&1)"
eq "the corpus holds both verdicts, so agreement is not agreement on a constant" "true|true" \
   "$(has true "$_pl")|$(has false "$_pl")"
eq "the Perl reader and kbcard agree on every pair" "$_pl" "$(_kb_verdicts "$TWIN_RULE")"
# Control: the two readers are compared on the same rule, so a rule both read differently must
# still agree, and a scorer that ignores one key must not. Plant a file whose stop list empties.
jq '.twin.stop_words = []' "$RULES" > "$TMP/twin-planted.json"
eq "  control: on a planted rule file both readers move together" \
   "$(perl "$TMP/twin-reader.pl" "$TMP/twin-planted.json" "$TMP/twin-corpus.txt")" \
   "$(_kb_verdicts "$(jq -c '.twin' "$TMP/twin-planted.json")")"
eq "  control: …and the planted file changes at least one verdict, so the comparison can differ" "false" \
   "$([[ "$(perl "$TMP/twin-reader.pl" "$TMP/twin-planted.json" "$TMP/twin-corpus.txt")" == "$_pl" ]] && echo true || echo false)"
unset -f _readme_twin _rd_keys _kb_verdicts

# ---------------------------------------------------------------------------
echo "== create-card as a process: the refusal, the override, the second board =="
kb_stub_scrub_env
STAGES=$'export KB_STAGE_BACKLOG=48\nexport KB_STAGE_WONT_DO=50'
kb_stub_board_config dev 42 "$STAGES" 'export KB_TWIN_BOARDS="other, gone"'
kb_stub_board_config solo 44 "$STAGES"
kb_stub_board_config other 43 "$STAGES"
kb_stub_install
# The twin board listed but with no env on this box is `gone`; the legs that need a readable list
# use the `pair` board, which names `other` only.
kb_stub_board_config pair 45 "$STAGES" 'export KB_TWIN_BOARDS=other'
kb_stub_board_config selfref 46 "$STAGES" 'export KB_TWIN_BOARDS=selfref'
OWN_TITLE="Weekly security scan fails on the sandbox host"
OTHER_TITLE="Sandbox weekly security scan, again"
NEW_TITLE="Sandbox host weekly security scan keeps failing"
TW_OWN="$(printf '{"data":[%s,%s],"meta":{"total":2}}' "$(card 701 50 "$OWN_TITLE")" "$(card 702 48 "Rotate the release signing key")")"
TW_OTHER="$(printf '{"data":[%s],"meta":{"total":1}}' "$(card 801 48 "$OTHER_TITLE")")"
export TW_OWN TW_OTHER
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json?q=board_id=43*) [[ -n "${TW_FAIL_OTHER:-}" ]] && printf '500\n{"message":"down"}' || printf '200\n%s' "$TW_OTHER" ;;
        "GET "*/tasks/search.json?q=board_id=4[2456]*) [[ -n "${TW_FAIL_OWN:-}" ]] && printf '500\n{"message":"down"}' || printf '200\n%s' "$TW_OWN" ;;
        "POST "*/tasks.json) printf '201\n{"data":{"id":909,"name":"probe","workflow_stage_id":48}}' ;;
    esac
}
export -f kb_stub_route
kbc() { kb_stub_reset; rc=0; out="$("$BIN" "$@" 2>"$TMP/e" </dev/null)" || rc=$?; err="$(cat "$TMP/e")"; }
CC=(create-card --type fr)

kbc --board solo "${CC[@]}" --name "Export the nightly report as a spreadsheet"
eq "control: an unrelated title → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …after one read of its own board, and no other" "1|1" \
   "$(kb_stub_count GET 'board_id=44')|$(kb_stub_count GET /tasks/search.json)"

kbc --board solo "${CC[@]}" --name "$NEW_TITLE"
eq "a twin on its own board → rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …the refusal lists the card as id · board · column · title" "true" \
   "$(has "701 · solo · wont_do · $OWN_TITLE" "$err")"
eq "  …a card in a finished column counts too (701 is in wont_do)" "true" "$(has '701 ·' "$err")"
eq "  …and an unrelated card on the board is not listed" "false" "$(has '702' "$err")"
eq "  …it says why it stopped and what to decide" "true|true" \
   "$(has 'possible duplicate' "$err")|$(has 'same work' "$err")"
eq "  …and names the override with every listed id" "true" "$(has '--not-duplicate-of 701' "$err")"
eq "  …stdout stays empty (it is the write echo's)" "" "$out"

kbc --board solo "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 701
eq "--not-duplicate-of naming the listed card → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …and the ruling is said on stderr" "true" "$(has 'not a duplicate of 701' "$err")"

kbc --board pair "${CC[@]}" --name "$NEW_TITLE"
eq "KB_TWIN_BOARDS: a twin on each board → rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …the second board was read with its own board id" "1" "$(kb_stub_count GET 'board_id=43')"
eq "  …both cards are listed, each under its board" "true|true" \
   "$(has "701 · pair · wont_do · $OWN_TITLE" "$err")|$(has "801 · other · backlog · $OTHER_TITLE" "$err")"
eq "  …and the override names both" "true" "$(has '--not-duplicate-of 701,801' "$err")"
kbc --board pair "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 801
eq "--not-duplicate-of naming only one of two → rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …and the refusal names the one still unruled" "true" "$(has 'does not name 701' "$err")"
kbc --board pair "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 801,701
eq "--not-duplicate-of naming both, in any order → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
kbc --board selfref "${CC[@]}" --name "$NEW_TITLE"
eq "KB_TWIN_BOARDS naming the board itself → rc 2, and that board is read once" "2|1" \
   "$rc|$(kb_stub_count GET 'board_id=46')"
eq "  …and its twin is listed once" "1" "$(grep -c '^  701 ·' <<<"$err")"
kbc --board solo "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 9999
eq "--not-duplicate-of naming a card that is not listed → rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"

echo "-- a title cannot move or erase text on the terminal --"
# `ESC[1A ESC[2K` erases the line above it: here the name of another listed card.
TW_OWN_PLAIN="$TW_OWN" TW_OTHER_PLAIN="$TW_OTHER"
TW_OWN="$(printf '{"data":[%s],"meta":{"total":1}}' "$(card 701 50 $'\e[1A\e[2K'"$OWN_TITLE")")"
TW_OTHER="$(printf '{"data":[%s],"meta":{"total":1}}' "$(card 801 48 "$OTHER_TITLE"$'\xc2\x9b1A\xc2\x9b2K\r')")"
kbc --board pair "${CC[@]}" --name "$NEW_TITLE"
eq "titles with control characters on both boards → still rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …no control character is printed" "0" "$(_ctl_count "$err")"
eq "  …each card keeps its own line, its id readable" "true|true" \
   "$(has $'\n'"  701 · pair · wont_do · ?[1A?[2K$OWN_TITLE"$'\n' "$err")|$(has $'\n'"  801 · other · backlog · $OTHER_TITLE?1A?2K "$'\n' "$err")"
eq "  …and the override names both" "true" "$(has '--not-duplicate-of 701,801' "$err")"
kbc --board pair "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 701,801
eq "  …and it is accepted: rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  control: the count sees the characters in the stored titles" "5" \
   "$(_ctl_count "$(jq -r '.data[].name' <<<"$TW_OWN$TW_OTHER")")"
TW_OWN="$TW_OWN_PLAIN" TW_OTHER="$TW_OTHER_PLAIN"; unset TW_OWN_PLAIN TW_OTHER_PLAIN PLAIN_TITLE

echo "-- refusals made before any request --"
kbc --board solo "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 70x
eq "--not-duplicate-of with a non-id → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
kbc --board solo "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of 701,,702
eq "--not-duplicate-of with an empty member → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
kbc --board solo "${CC[@]}" --name "$NEW_TITLE" --not-duplicate-of ''
eq "--not-duplicate-of with no value → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"

echo "-- a board that cannot be read refuses; it never passes --"
TW_FAIL_OWN=1 kbc --board solo "${CC[@]}" --name "Export the nightly report as a spreadsheet"
eq "its own board's read fails → rc 1, NO card created" "1|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …naming the board and the fetch rc" "true|true" "$(has 'board solo' "$err")|$(has 'fetch rc=' "$err")"
TW_FAIL_OTHER=1 kbc --board pair "${CC[@]}" --name "Export the nightly report as a spreadsheet"
eq "a KB_TWIN_BOARDS board's read fails → rc 1, NO card created" "1|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …naming that board" "true" "$(has 'board other' "$err")"
kbc --board dev "${CC[@]}" --name "Export the nightly report as a spreadsheet"
eq "a KB_TWIN_BOARDS board with no env on this box → rc 2, NO card created" "2|0" "$rc|$(kb_stub_count POST /tasks.json)"
eq "  …naming the key and the board" "true|true" "$(has 'KB_TWIN_BOARDS' "$err")|$(has "'gone'" "$err")"

echo "-- KB_TWIN_BOARDS is a board-env key --"
# Exported in the calling shell it must not reach a board whose env declares none: kb_board_keys_unset
# clears it before the board env is sourced, so `solo` reads its own board only.
KB_TWIN_BOARDS=other kbc --board solo "${CC[@]}" --name "Export the nightly report as a spreadsheet"
eq "an exported KB_TWIN_BOARDS does not reach a board env that declares none" "0|0" \
   "$rc|$(kb_stub_count GET 'board_id=43')"

echo "-- a rule file the check cannot use refuses; it never passes --"
RF_DIR="$TMP/rule-file"; _cp_bin "$BIN" "$RF_DIR"
# kbc_rules <jq filter> [title] — create a card under the shipped rule file edited by the filter. The
# default title HAS a twin on its board, so a check that turned itself off would POST it.
kbc_rules() {
    jq "$1" "$RULES" > "$RF_DIR/_card-text-rules.json"
    BIN="$RF_DIR/kbcard" kbc --board solo "${CC[@]}" --name "${2:-$NEW_TITLE}"
}
kbc_rules .
eq "control: the shipped rule file, unedited → the twin is found" "2|true" "$rc|$(has 'possible duplicate' "$err")"
kbc_rules 'del(.twin)'
eq "no twin section → rc 2, NO request, saying so" "2|0|true" "$rc|$(kb_stub_total)|$(has 'has no twin section' "$err")"
# Every key the shipped section holds, so a key added to it is driven here too.
while IFS=$'\t' read -r key type; do
    if [[ "$type" == number ]]; then
        edit="a number in quotes"; kbc_rules ".twin.$key |= tostring"; found=string
    else
        edit="a number"; kbc_rules ".twin.$key = 5"; found=number
    fi
    eq "$key written as $edit → rc 2, NO request, naming the key and both types" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has "$key must be of type $type, not $found" "$err")"
    kbc_rules "del(.twin.$key)"
    eq "$key missing → rc 2, NO request, naming the key" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has "$key must be of type $type, not null" "$err")"
done < <(jq -r '.twin | to_entries[] | [.key, (.value | type)] | @tsv' "$RULES")
kbc_rules '.twin.min_shared |= tostring | .twin.min_token_length |= tostring'
eq "two keys of the wrong type → both named in one refusal" "true|true" \
   "$(has 'min_shared must be' "$err")|$(has 'min_token_length must be' "$err")"
# With a capture group, jq's scan returns the groups instead of the word, and the twin is missed.
# The second pattern's group takes no part in most matches; the third names its group.
for ere in '([a-z0-9]+)' '([0-9]+)|[a-z]+' '(?<word>[a-z0-9]+)'; do
    kbc_rules ".twin.token_ere = \"$ere\""
    eq "token_ere '$ere' has a capture group → rc 2, NO request, naming the key" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has 'token_ere must not have a capture group' "$err")"
done
for ere in '(?:[a-z0-9])+' '[a-z0-9(]+' '[a-z0-9]+|\\('; do
    kbc_rules ".twin.token_ere = \"$ere\""
    eq "  control: token_ere '$ere' has none → accepted, and the twin is found" "2|true" \
       "$rc|$(has 'possible duplicate' "$err")"
done
kbc_rules '.twin.token_ere = ""'
eq "an empty token_ere → rc 2, NO request, naming the key" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'token_ere must not be empty' "$err")"
# Shared words over all words is never above 1, so a percentage would let every title through.
kbc_rules '.twin.min_share_of_union = 30'
eq "min_share_of_union 30 → rc 2, NO request, naming the key" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'min_share_of_union must be a fraction no greater than 1' "$err")"
kbc_rules '.twin.min_share_of_union = 1' "$OWN_TITLE"
eq "  control: min_share_of_union 1 → accepted, and a title with the same words is found" "2|true" \
   "$rc|$(has 'possible duplicate' "$err")"
kbc_rules '.twin.min_share_of_union = "30"'
eq "min_share_of_union \"30\" → refused for its type only" "2|true|false" \
   "$rc|$(has 'min_share_of_union must be of type number' "$err")|$(has 'must be a fraction' "$err")"
# The right type, and still unusable: only the scoring itself can find this one.
kbc_rules '.twin.token_ere = "[a-z"'
eq "a token_ere jq cannot compile → rc 2, NO card created, naming the board" "2|0|true" \
   "$rc|$(kb_stub_count POST /tasks.json)|$(has 'could not score the cards of board solo' "$err")"

echo "-- the control: the refusal is the twin check's --"
# With the check's return removed, the SAME twin title must reach the wire; otherwise the
# "NO card created" assertions above would hold for a call that could never have been sent.
MUT_DIR="$TMP/mut"; _cp_bin "$BIN" "$MUT_DIR"
cp "$(dirname "$(readlink -f "$BIN")")/_card-text-rules.json" "$MUT_DIR/"
sed 's/^\(    _kbc_twin_check "\$name" "\$not_dup"\) || return \$?$/\1 || :/' "$(readlink -f "$BIN")" > "$MUT_DIR/kbcard"
chmod +x "$MUT_DIR/kbcard"
cmp -s "$MUT_DIR/kbcard" "$(readlink -f "$BIN")" && bad "the mutation matched nothing — the control would run the unmutated check"
kb_stub_reset; rc=0; "$MUT_DIR/kbcard" --board solo "${CC[@]}" --name "$NEW_TITLE" </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the check's return, the same twin title is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"

unset -f kb_stub_route kbc kbc_rules card twin
unset TW_OWN TW_OTHER
_summary "kbcard-twin-selftest"
