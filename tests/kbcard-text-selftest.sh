#!/usr/bin/env bash
# kbcard-text-selftest.sh — the text of a card, over a faked kanban: the filing bar, and the
# plain-language rules of bin/_card-text-rules.json.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
_mktmp_scratch --home

# ---------------------------------------------------------------------------
echo "== create-card: the filing bar — the description states its IMPACT (README.md § kbcard create-card — the filing bar) =="
# DEFAULT ON: the `dev` board env below declares NO KB_MINT_BAR (KB_STUB_MINT_BAR empty), which
# is the state every board env written before the bar existed is in. Every refusal is asserted
# with ZERO requests, and the mutant control at the end is what attributes that to the bar.
_fresh_home
KB_STUB_MINT_BAR='' kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_board_config offbar 43 'export KB_STAGE_BACKLOG=48'                       # KB_MINT_BAR=off
KB_STUB_MINT_BAR=Off kb_stub_board_config oddbar 44 'export KB_STAGE_BACKLOG=48'  # not exactly `off`
KB_STUB_MINT_BAR=on kb_stub_board_config onbar 45 'export KB_STAGE_BACKLOG=48'    # the explicit ON
kb_stub_install
MB_CARD='{"data":{"id":606,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
export MB_CARD
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "POST "*/tasks.json) printf '201\n%s' "$MB_CARD" ;;
    esac
}
export -f kb_stub_route
# mbar <label> <want-rc> <args…> — one create-card, and the request count its rc implies: a pass
# is exactly one POST, a refusal is NO request at all.
mbar() {
    local label="$1" want="$2"; shift 2
    kbc "$@"
    if [[ "$want" == 0 ]]; then
        eq "$label → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
    else
        eq "$label → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
    fi
}
MB=(create-card --type fr --name probe)
# D1 (README.md § Plain-language card text) is part of the bar, so a description that clears it
# carries a plain-language summary, the divider line, and the IMPACT line below the divider.
TN=$'What it is, in plain words.\n\nTechnical notes (for agents)\n'

echo "-- each of the four kinds passes --"
mbar "IMPACT: RUNTIME"   0 "${MB[@]}" --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
mbar "IMPACT: SECURITY"  0 "${MB[@]}" --description $'the token leaks\nTechnical notes (for agents)\nIMPACT: SECURITY'
mbar "IMPACT: REQUESTED + REQUESTED BY" 0 "${MB[@]}" \
     --description "$TN"$'IMPACT: REQUESTED\nREQUESTED BY: operator 2026-10-11, "add a --foo flag"'
mbar "IMPACT: BELOW-BAR + BELOW-BAR REASON" 0 "${MB[@]}" \
     --description "$TN"$'IMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer committed to it in the thread'
eq "  …and the description goes on the wire unchanged" '"What it is, in plain words.\n\nTechnical notes (for agents)\nIMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer committed to it in the thread"' \
   "$(kb_stub_bodies POST /tasks.json | jq -c .description)"

echo "-- spellings the bar accepts --"
mbar "markdown emphasis: **IMPACT:** RUNTIME" 0 "${MB[@]}" --description "$TN"$'body\n**IMPACT:** RUNTIME'
mbar "lower case, a list/quote prefix: > - **impact:** security" 0 "${MB[@]}" --description "$TN"'> - **impact:** security'
mbar "emphasis on both labels: **IMPACT:** REQUESTED / **REQUESTED BY:** …" 0 "${MB[@]}" \
     --description "$TN"$'**IMPACT:** REQUESTED\n**REQUESTED BY:** operator, 2026-10-11'
printf '# title\r\n\r\nTechnical notes (for agents)\r\n**IMPACT:** BELOW-BAR\r\n**BELOW-BAR REASON:** paid-for analysis\r\n' > "$TMP/mb-crlf.md"
mbar "--description-file (a CRLF file, through the same reader)" 0 "${MB[@]}" --description-file "$TMP/mb-crlf.md"

echo "-- refusals: rc 2, before any request --"
mbar "no description at all" 2 "${MB[@]}"
eq "  …names the missing IMPACT line"           "true" "$(has 'states no IMPACT line' "$err")"
eq "  …lists the vocabulary"                    "true" "$(has 'IMPACT: RUNTIME | SECURITY | REQUESTED | BELOW-BAR' "$err")"
eq "  …and points at the doc that owns the bar" "true" "$(has 'README.md § kbcard create-card — the filing bar' "$err")"
mbar "a description with no IMPACT line" 2 "${MB[@]}" --description 'just a body'
mbar "an IMPACT label that is not at line start" 2 "${MB[@]}" --description 'see IMPACT: RUNTIME below'
mbar "an IMPACT kind outside the vocabulary" 2 "${MB[@]}" --description 'IMPACT: COSMETIC'
mbar "an IMPACT label with no kind" 2 "${MB[@]}" --description 'IMPACT:'
mbar "IMPACT: REQUESTED without REQUESTED BY" 2 "${MB[@]}" --description 'IMPACT: REQUESTED'
eq "  …names the missing REQUESTED BY line" "true" "$(has 'REQUESTED BY:' "$err")"
mbar "IMPACT: REQUESTED with an EMPTY REQUESTED BY (emphasis only)" 2 "${MB[@]}" \
     --description $'**IMPACT:** REQUESTED\n**REQUESTED BY:**'
mbar "IMPACT: BELOW-BAR without BELOW-BAR REASON" 2 "${MB[@]}" --description 'IMPACT: BELOW-BAR'
eq "  …names the missing BELOW-BAR REASON line" "true" "$(has 'BELOW-BAR REASON:' "$err")"
mbar "IMPACT: BELOW-BAR with an EMPTY reason" 2 "${MB[@]}" --description $'IMPACT: BELOW-BAR\nBELOW-BAR REASON:   '
printf 'no impact here\n' > "$TMP/mb-none.md"
mbar "--description-file with no IMPACT line" 2 "${MB[@]}" --description-file "$TMP/mb-none.md"
mbar "the IMPACT line in --name, not the description" 2 create-card --type fr --name 'IMPACT: RUNTIME'

echo "-- the opt-out is the board env's, exactly 'off' --"
mbar "KB_MINT_BAR=off in the board env: an IMPACT-less card passes" 0 --board offbar "${MB[@]}" --description 'just a body'
mbar "KB_MINT_BAR=off: no description at all passes too" 0 --board offbar "${MB[@]}"
mbar "KB_MINT_BAR=Off (not exactly 'off') stays ON" 2 --board oddbar "${MB[@]}" --description 'just a body'
eq "  …and WARNS that the value is not the opt-out" "true" "$(has "KB_MINT_BAR='Off'" "$err")"
mbar "KB_MINT_BAR=Off: a card that clears the bar still passes" 0 --board oddbar "${MB[@]}" --description "$TN"'IMPACT: RUNTIME'
eq "  …still warning" "true" "$(has "KB_MINT_BAR='Off'" "$err")"
mbar "KB_MINT_BAR=on is ON" 2 --board onbar "${MB[@]}" --description 'just a body'
eq "  …and is not warned about" "false" "$(has "KB_MINT_BAR=" "$err")"
# A board key, so the CALLING shell cannot switch it off (card#10858's one-source rule): an
# exported KB_MINT_BAR=off — e.g. left behind by sourcing the offbar env — does not reach `dev`.
export KB_MINT_BAR=off
mbar "an exported KB_MINT_BAR=off does not opt a board out" 2 "${MB[@]}" --description 'just a body'
# …and that is kb_board_keys_unset's doing: with KB_MINT_BAR dropped from the lib's unset, the
# exported value survives the board env (which declares none) and the same call is POSTed.
_rmut mint-bar-leak '' MB_LEAK 's/^    unset KB_BOARD_ID KB_WORKFLOW_ID KB_TYPING_MODE KB_MINT_BAR KB_TITLE_BAR KB_TWIN_BOARDS \\$/    unset KB_BOARD_ID KB_WORKFLOW_ID KB_TYPING_MODE KB_TITLE_BAR KB_TWIN_BOARDS \\/'
kb_stub_reset; rc=0; "$MB_LEAK" "${MB[@]}" --description 'just a body' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the unset, the exported off leaks and the call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
unset KB_MINT_BAR

# THE CONTROL: with the bar's `return 2` removed, the same IMPACT-less call must REACH the wire —
# so the zero-request refusals above are the bar's, not a call that could never have been sent.
_rmut mint-bar 's/^    _kbc_mint_bar "\$desc" || return 2$/    _kbc_mint_bar "$desc" || :/' MB_MUT
kb_stub_reset; rc=0; "$MB_MUT" "${MB[@]}" --description 'just a body' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the bar's return, the same call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
unset -f kb_stub_route mbar
unset MB_CARD MB MB_MUT MB_LEAK

# ---------------------------------------------------------------------------
echo "== plain-language card text: the rule file, T1-T6, D1, tags, --component / --risk (README.md § Plain-language card text) =="
# Every refusal below is asserted on its MESSAGE and on the request count it implies (none), and each
# has a known-good twin that IS written — so a refusal is the rule's, not a call that never sends.
RULES="$HERE/../bin/_card-text-rules.json"

echo "-- the rule file: parses, is schema 1, and every pattern is usable --"
eq "the rule file is one JSON object of schema 1" "agent-board-toolkit/card-text-rules|1" \
   "$(jq -r '"\(.schema)|\(.schema_version)"' "$RULES" 2>/dev/null)"
eq "it declares the FR's rule ids, once each" "D1 T1 T2 T3 T4 T5 T6" \
   "$(jq -r '[.title.rules[].id, .description.rules[].id] | sort | join(" ")' "$RULES")"
eq "every check is a kind kbcard applies" "" \
   "$(jq -r '.title.rules[] | .id as $i | .checks[] | select(.kind | IN("max_length", "prefix", "ere") | not) | "\($i):\(.kind)"' "$RULES")"
eq "every ere check names a boundary kbcard applies" "" \
   "$(jq -r '.title.rules[].checks[] | select(.kind == "ere") | select(.boundary | IN("word", "start", "none") | not) | .ere' "$RULES")"
_rf_bad=""
while IFS= read -r _re; do
    _rc=0; ( LC_ALL=C; [[ "x" =~ $_re ]] ) 2>/dev/null || _rc=$?
    [[ "$_rc" != 2 ]] || _rf_bad+="does-not-compile:$_re "
    if ( LC_ALL=C; [[ "" =~ ^($_re)$ ]] ); then _rf_bad+="matches-empty:$_re "; fi
done < <(jq -r '.title.rules[].checks[] | select(.kind == "ere") | .ere' "$RULES")
eq "every pattern compiles as a bash ERE and none matches the empty string" "" "$_rf_bad"
# The control for that loop: a pattern that matches the empty string IS caught by the same test.
eq "  control: the empty-match test catches [0-9]*" "true" "$( ( LC_ALL=C; [[ "" =~ ^([0-9]*)$ ]] ) && echo true || echo false)"
# README restates the closed lists for a human reader; this holds it level with the file.
_rd_sec="$(awk '/^## Plain-language card text/{f=1} f && /^## `kbcard field`/{exit} f' "$HERE/../README.md")"
_rd_miss=""
while IFS= read -r _v; do
    [[ "$(has "$_v" "$_rd_sec")" == true ]] || _rd_miss+="$_v "
done < <(jq -r '(.title.rules[].checks[] | select(.kind == "prefix") | .values[]),
                (.title.rules[].checks[] | select(.kind == "max_length") | "at most \(.limit) characters"),
                (.description.rules[].divider), (.tags.refused_prefixes[].prefix),
                (.tags.refused_on_native_type_boards[].prefix)' "$RULES")
eq "README § Plain-language card text names every closed-list value the rule file holds" "" "$_rd_miss"
eq "  control: that section was found at all" "true" "$(has 'Technical notes (for agents)' "$_rd_sec")"
# README § kbcard create-card — the filing bar keeps a table of the IMPACT kinds for a human reader
# (what each is for); its kinds and required lines must EQUAL the rule file's, in order.
_rd_kinds() {   # <readme> — `KIND|REQUIRED LINE: <text>` per table row
    awk '/^## `kbcard create-card` — the filing bar/{f=1; next} f && /^## /{exit} f' "$1" \
        | sed -nE 's/^\| `([A-Z0-9-]+)` \|[^|]*\| (a `([^`]*)` line|—) \|$/\1|\3/p'
}
_fb_kinds() {   # <rules>
    jq -r '.description.filing_bar.kinds[] | "\(.kind)|\(if .requires_line then "\(.requires_line): \(.requires_text)" else "" end)"' "$1"
}
eq "README's filing-bar kind table equals the rule file's kinds and required lines" "$(_fb_kinds "$RULES")" "$(_rd_kinds "$HERE/../README.md")"
eq "  control: the table was read at all" "true" "$(has 'REQUESTED|REQUESTED BY: <who, when, the ask>' "$(_rd_kinds "$HERE/../README.md")")"
jq '.description.filing_bar.kinds += [{"kind": "PLANTED"}]' "$RULES" > "$TMP/fb-planted.json"
eq "  control: a kind added to the rule file alone makes the two differ" "false" \
   "$([[ "$(_fb_kinds "$TMP/fb-planted.json")" == "$(_rd_kinds "$HERE/../README.md")" ]] && echo true || echo false)"
sed 's/^| `BELOW-BAR` |.*$//' "$HERE/../README.md" > "$TMP/fb-readme.md"
eq "  control: a kind dropped from README's table alone makes the two differ" "false" \
   "$([[ "$(_fb_kinds "$RULES")" == "$(_rd_kinds "$TMP/fb-readme.md")" ]] && echo true || echo false)"
unset -f _rd_kinds _fb_kinds

echo "-- the rule file's patterns are portable: a PCRE reader following README's algorithm agrees with kbcard --"
# README.md § The rule file's schema claims the patterns carry no backslash inside a bracket
# expression, never contain the delimiter `@`, and mean the same to a PCRE reader. Each claim is
# checked here over EVERY pattern the file holds (every string under a key `ere` or `*_ere`, so a
# pattern added under a new key is covered), and each check has a planted control that fails it.
_need -x "$(command -v perl || echo /no-perl-on-PATH)" perl
_ere_all() { jq -r '[paths(type == "string") as $p | select($p[-1] | tostring | test("^ere$|_ere$")) | getpath($p)] | .[]' "$1"; }
cat > "$TMP/ctr-reader.pl" <<'PERL'
use strict; use warnings; use JSON::PP; use Encode ();
# A second reader of bin/_card-text-rules.json, written from README.md § The rule file's schema.
# Modes: brackets <pattern> | titles <rules> <corpus> | descriptions <rules> <file>...
my $mode = shift @ARGV;
sub bracket_backslash {    # 1 when a `\` sits inside a bracket expression, else 0
    my ($p) = @_; my ($i, $n) = (0, length $p);
    while ($i < $n) {
        my $c = substr($p, $i, 1);
        if ($c eq '\\') { $i += 2; next }
        if ($c ne '[') { $i++; next }
        $i++; $i++ if substr($p, $i, 1) eq '^';
        my $first = $i;
        while ($i < $n) {
            my $d = substr($p, $i, 1);
            last if $d eq ']' && $i > $first;
            if ($d eq '[' && substr($p, $i + 1, 1) =~ /[:.=]/) {
                my $e = index($p, substr($p, $i + 1, 1) . ']', $i + 2);
                return 1 if $e < 0; $i = $e + 2; next;
            }
            return 1 if $d eq '\\';
            $i++;
        }
        $i++;
    }
    return 0;
}
if ($mode eq 'brackets') { print bracket_backslash($ARGV[0]), "\n"; exit 0 }
my $R = do { local $/; open my $fh, '<', shift @ARGV or die "rules: $!"; decode_json(<$fh>) };
sub rx { my ($re, $ic) = @_; return $ic ? qr/(?aai:$re)/ : qr/(?aa:$re)/ }
sub norm { my ($w) = @_; $w =~ s/[ \t\r\n\x0b\f]+/ /g; $w =~ s/^ //; $w =~ s/ $//; return $w }
sub leftmost {
    my ($t, $re, $b, $ic) = @_; my $q = rx($re, $ic);
    if ($b eq 'word')  { return $t =~ /(?<![A-Za-z0-9_])($q)(?![A-Za-z0-9_])/ ? ($-[1], $1) : () }
    if ($b eq 'start') { return $t =~ /^($q)/ ? (0, $1) : () }
    return $t =~ /($q)/ ? ($-[1], $1) : ();
}
if ($mode eq 'titles') {
    open my $c, '<', shift @ARGV or die "corpus: $!";
    while (my $title = <$c>) {
        chomp $title; print "=== $title\n";
        (my $trim = $title) =~ s/^[ \t\r\n\x0b\f]+|[ \t\r\n\x0b\f]+$//g;
        my $w = norm($title);
        for my $rule (@{ $R->{title}{rules} }) {
            for my $ck (@{ $rule->{checks} }) {
                if ($ck->{kind} eq 'max_length') {
                    my $len = length Encode::decode('UTF-8', $trim);
                    print "L\t$rule->{id}\t$len\t$ck->{limit}\n" if $len > $ck->{limit};
                } elsif ($ck->{kind} eq 'prefix') {
                    for my $v (@{ $ck->{values} }) {
                        next unless index($w, $v) == 0;
                        print "F\t$rule->{id}\t$v\n"; $w = norm(' ' . substr($w, length $v));
                    }
                } else {
                    while (my ($at, $tok) = leftmost($w, $ck->{ere}, $ck->{boundary}, $ck->{ignore_case})) {
                        die "empty match\n" if $tok eq '';
                        print "F\t$rule->{id}\t$tok\n";
                        $w = norm(substr($w, 0, $at) . ' ' . substr($w, $at + length $tok));
                    }
                }
            }
        }
        print "R\t$w\n";
    }
    exit 0;
}
if ($mode eq 'descriptions') {
    my $D = $R->{description}; my $fb = $D->{filing_bar};
    my ($div) = map { $_->{divider} } grep { $_->{id} eq 'D1' } @{ $D->{rules} };
    my $lab = sub { (my $l = $_[0]) =~ s/ /$fb->{label_space_ere}/g; $D->{line_lead_ere} . $l . $fb->{label_sep_ere} };
    for my $f (@ARGV) {
        my $text = do { local $/; open my $fh, '<', $f or die; <$fh> };
        my @lines = split /\n/, $text, -1;
        my ($kind, $kind_at, $div_at, $above, $req) = ('', -1, -1, 0, '');
        for my $n (0 .. $#lines) {
            my $up = uc $lines[$n];
            if ($kind eq '') {
                for my $k (@{ $fb->{kinds} }) {
                    next unless $up =~ rx($lab->($fb->{label}) . $k->{kind} . $fb->{kind_end_ere});
                    ($kind, $kind_at, $req) = ($k->{kind}, $n, $k->{requires_line} // ''); last;
                }
            }
            next if $div_at >= 0;
            (my $rest = $up) =~ s/${\ rx($D->{line_lead_ere})}//;
            $rest =~ s/${\ rx($D->{line_trail_ere})}//;
            if ($rest eq uc $div) { $div_at = $n } elsif ($lines[$n] !~ /^[ \t\r\n\x0b\f]*$/) { $above = 1 }
        }
        my $have = $req eq '' ? 1 : scalar grep { uc($_) =~ rx($lab->($req) . $fb->{value_ere}) } @lines;
        my $v = $kind eq '' ? 'noimpact' : !$have ? 'noreq' : $div_at < 0 ? 'nodiv'
              : !$above ? 'noabove' : $kind_at < $div_at ? 'above' : 'ok';
        print "$v\n";
    }
    exit 0;
}
if ($mode eq 'derived') {
    my $D = $R->{description}; my $fb = $D->{filing_bar};
    my $lab = sub { (my $l = $_[0]) =~ s/ /$fb->{label_space_ere}/g; $D->{line_lead_ere} . $l . $fb->{label_sep_ere} };
    for my $f (@ARGV) {
        my $text = do { local $/; open my $fh, '<', $f or die; <$fh> };
        my @up = map { uc } split /\n/, $text, -1;
        my $kind = '';
        LINE: for my $u (@up) {
            for my $k (@{ $fb->{kinds} }) {
                if ($u =~ rx($lab->($fb->{label}) . $k->{kind} . $fb->{kind_end_ere})) { $kind = $k->{kind}; last LINE }
            }
        }
        my @tags;
        for my $t (@{ $D->{derived_tags} // [] }) {
            next unless $kind ne '' && $t->{kind} eq $kind;
            my ($line) = grep { $_ =~ rx($lab->($t->{line}) . $fb->{value_ere}) } @up;
            next unless defined $line;
            for my $w (@{ $t->{leading_words} }) {
                (my $wr = $w) =~ s/ /$fb->{label_space_ere}/g;
                if ($line =~ rx($lab->($t->{line}) . $wr . $t->{word_end_ere})) { push @tags, $t->{tag}; last }
            }
        }
        print join(',', @tags) || '-', "\n";
    }
    exit 0;
}
die "mode?\n";
PERL
# kbcard's own answer over the same inputs, from the kbcard under test, against <rules>.
_kbc_titles() {   # <rules> <corpus>
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; _kbc_rules || exit 2
             while IFS= read -r t; do printf "=== %s\n" "$t"; _kbc_title_findings "$t"; done < "$3"' _ "$BIN" "$1" "$2"
}
_kbc_descs() {    # <rules> <file>...
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; shift 2
             for f in "$@"; do
                 d="$(cat "$f"; printf x)"; d="${d%x}"; rc=0
                 err="$(KB_MINT_BAR=on _kbc_mint_bar "$d" probe 2>&1)" || rc=$?
                 case "$rc:$err" in
                     0:*) echo ok ;; *"states no"*) echo noimpact ;; *"no non-empty"*) echo noreq ;;
                     *"has no '"'"'"*) echo nodiv ;; *"no plain-language text above"*) echo noabove ;;
                     *"sits above"*) echo above ;; *) echo "other:$rc" ;;
                 esac
             done' _ "$BIN" "$@"
}

_bs_hit=""
while IFS= read -r _re; do
    [[ "$(perl "$TMP/ctr-reader.pl" brackets "$_re")" == 0 ]] || _bs_hit+="$_re "
done < <(_ere_all "$RULES")
eq "no pattern in the rule file has a backslash inside a bracket expression" "" "$_bs_hit"
eq "  control: the bracket check flags a planted [\\.]" "1" "$(perl "$TMP/ctr-reader.pl" brackets '[\.]')"
eq "  control: …and not \\[[^]]*\\] or [[:space:]*_]" "0|0" \
   "$(perl "$TMP/ctr-reader.pl" brackets '\[[^]]*\]')|$(perl "$TMP/ctr-reader.pl" brackets '[[:space:]*_]')"
eq "the patterns were found at all (title and filing-bar keys alike)" "true|true" \
   "$(has 'rc[[:space:]]+[0-9]+' "$(_ere_all "$RULES")")|$(has '[^[:space:]*_]' "$(_ere_all "$RULES")")"
eq "no pattern contains @, the delimiter README names for a PCRE reader" "" "$(_ere_all "$RULES" | command grep -F '@' || true)"
eq "the filing-bar labels and kinds are plain literal text (A-Z, 0-9, -, and spaces in a label)" "" \
   "$(jq -r '.description.filing_bar | (.label, .kinds[].requires_line // empty | select(test("^[A-Z0-9 -]+$") | not)),
             (.kinds[].kind | select(test("^[A-Z0-9-]+$") | not))' "$RULES")"
eq "each derived tag's line and leading words are plain literal text, and its kind is a filing-bar kind" "" \
   "$(jq -r '[.description.filing_bar.kinds[].kind] as $k | .description.derived_tags[]
             | ((.line, .leading_words[]) | select(test("^[A-Z0-9 -]+$") | not)), (.kind | select(IN($k[]) | not))' "$RULES")"
eq "  control: the derived-tag fields were found at all" "REQUESTED|REQUESTED BY|2" \
   "$(jq -r '.description.derived_tags[0] | "\(.kind)|\(.line)|\(.leading_words | length)"' "$RULES")"

cat > "$TMP/ctr-titles.txt" <<'CORPUS'
Card titles follow a plain-language format
Fix docs/SPRINT.md parsing and README.md.
Explain `foo` and `bar baz` usage
Follow up card#11140 and fw#12, PR 12, pr#5, DL-0288, #123 and the #1 priority
[fw] CLASS: kb_board_keys_unset() with $KB_MINT_BAR and ${HOME} and --name in ~/x and /home/kanban/y
SECURITY: Security: a selftest, selftests, seen-to-fail, canon #5, rc 2 and RC 2 and RC1
OPERATOR-DIRECTED: and/or plain words, e.g. a 50/50 split, my-tool.sh foo.bar.md
   padded    with	tabs   and Built: v0.47.0
Speed up render() and a.b::c() calls, snake_case_word, read-only mode
Pick x\y from the list
flag --x-
--x--
--flag-
CLASS: CLASS: x
SECURITY: CLASS: x
CORPUS
printf '%s\n' "$(printf 'a%.0s' {1..81})" "$(printf '\xc3\xa9%.0s' {1..81})" >> "$TMP/ctr-titles.txt"
_pt="$(perl "$TMP/ctr-reader.pl" titles "$RULES" "$TMP/ctr-titles.txt" 2>&1)"
_bt="$(_kbc_titles "$RULES" "$TMP/ctr-titles.txt" 2>&1)"
eq "titles: the PCRE reader's findings and rewrites equal kbcard's, title by title" "$_bt" "$_pt"
eq "  control: the corpus exercises every title rule" "T1 T2 T3 T4 T5 T6" \
   "$(printf '%s\n' "$_bt" | awk -F'\t' '$1 == "F" || $1 == "L" {print $2}' | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
# The planted control: a [\.] pattern means "backslash or dot" to kbcard's POSIX engine and "dot"
# to PCRE, and the corpus line `x\y` tells them apart — so this comparison can fail.
jq '(.title.rules[] | select(.id == "T3") | .checks) += [{"kind": "ere", "boundary": "none", "ignore_case": false, "what": "planted", "ere": "x[\\.]y"}]' \
   "$RULES" > "$TMP/ctr-planted.json"
eq "  control: with a planted x[\\.]y the bracket check flags it" "1" \
   "$(perl "$TMP/ctr-reader.pl" brackets "$(jq -r '.title.rules[] | select(.id == "T3") | .checks[-1].ere' "$TMP/ctr-planted.json")")"
eq "  control: …and the two readers DISAGREE on it" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" titles "$TMP/ctr-planted.json" "$TMP/ctr-titles.txt" 2>&1)" == "$(_kbc_titles "$TMP/ctr-planted.json" "$TMP/ctr-titles.txt" 2>&1)" ]] && echo true || echo false)"
# A flag token ending in `-` at the end of the title keeps its `-`: a word boundary that is end of
# text must not let the shorter token, followed by its own last `-`, win the match.
_tt() { printf '%s\n' "$1" > "$TMP/ctr-one.txt"; _kbc_titles "$RULES" "$TMP/ctr-one.txt" 2>&1 | sed 1d | tr '\t\n' ' |'; }
eq "the flag in 'flag --x-' is --x-, and the rewrite keeps no -" "F T3 --x-|R flag|" "$(_tt 'flag --x-')"
eq "the flag in '--x--' is --x--, and nothing is left" "F T3 --x--|R |" "$(_tt '--x--')"
eq "the flag in '--flag-' is --flag-, and nothing is left" "F T3 --flag-|R |" "$(_tt '--flag-')"
eq "  control: mid-title, the same flag was already whole" "F T3 --x-|R a b|" "$(_tt 'a --x- b')"
eq "a listed WORD: prefix is cut once: CLASS: CLASS: x keeps one" "F T6 CLASS:|R CLASS: x|" "$(_tt 'CLASS: CLASS: x')"
eq "  …and one a later cut exposes stays: SECURITY: CLASS: x keeps CLASS:" "F T6 SECURITY:|R CLASS: x|" "$(_tt 'SECURITY: CLASS: x')"
unset -f _tt

mkdir -p "$TMP/ctr-desc"
_cd() { printf '%s' "$2" > "$TMP/ctr-desc/$1"; }
_cd 01 $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME\n'
_cd 02 $'Summary.\n## **Technical notes (for agents):** ##\n> - **impact:** security'
_cd 03 $'Summary.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED  BY: operator, 2026-10-17'
_cd 04 $'Summary.\nTechnical notes (for agents)\n**IMPACT:** REQUESTED\n**REQUESTED BY:**   '
_cd 05 $'Summary.\nTechnical notes (for agents)\nIMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer asked'
_cd 06 $'Summary.\nIMPACT: RUNTIME\nTechnical notes (for agents)\nx'
_cd 07 $'\n  \nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 08 $'what broke\nIMPACT: RUNTIME'
_cd 09 $'Summary.\nTechnical notes (for agents)\nthe IMPACT: RUNTIME is mid-sentence'
_cd 10 $'Summary.\nTechnical notes (for agents)\nIMPACT: RUNTIMES'
_cd 11 $'Summary.\r\nTechnical notes (for agents)\r\nIMPACT: SECURITY\r\n'
_cd 12 $'Summary.\nTechnical notes (for agents) extra\nIMPACT: RUNTIME'
_cd 13 $'Summary.\nTechnical notes (for agents)\n\\IMPACT: RUNTIME'
_cd 14 $'Summary.\nTechnical notes (for agents)\nIMPACT: RUNTIME\nTechnical notes (for agents)'
_cd 15 $'\nTechnical notes (for agents)\nIMPACT: RUNTIME\nSummary.\nTechnical notes (for agents)'
_cd 16 $'\v\f \t\r\nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 17 $'\xc2\xa0\nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 18 $'Summary.\rTechnical notes (for agents)\rIMPACT: RUNTIME'
_pd="$(perl "$TMP/ctr-reader.pl" descriptions "$RULES" "$TMP"/ctr-desc/* 2>&1)"
_bd="$(_kbc_descs "$RULES" "$TMP"/ctr-desc/* 2>&1)"
eq "descriptions: the PCRE reader's filing-bar and D1 verdicts equal kbcard's" "$_bd" "$_pd"
eq "  control: the corpus reaches every verdict" "above noabove nodiv noimpact noreq ok" \
   "$(printf '%s\n' "$_bd" | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
# README.md § The rule file's schema states how a description is read; each statement has a case
# above whose verdict would differ were it false.
eq "the reading rules: a backslash is no lead, the first divider wins, blank is the six ASCII blanks, lines split on LF only" \
   "13:noimpact 14:ok 15:noabove 16:noabove 17:ok 18:noimpact" \
   "$(printf '%s\n' "$_bd" | awk 'NR >= 13 {printf "%s%d:%s", (NR > 13 ? " " : ""), NR, $0}')"
# The planted control: a [\\.] in the line lead means "backslash or dot" to kbcard's POSIX engine and
# "dot" to PCRE, and case 13's `\IMPACT:` line tells them apart — so this comparison can fail.
jq '.description.line_lead_ere = "^[[:space:]*_>#\\.-]*"' "$RULES" > "$TMP/ctr-dplanted.json"
eq "  control: with a planted [\\.] in the line lead the bracket check flags it" "1" \
   "$(perl "$TMP/ctr-reader.pl" brackets "$(jq -r '.description.line_lead_ere' "$TMP/ctr-dplanted.json")")"
eq "  control: …and the two readers DISAGREE on the descriptions" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" descriptions "$TMP/ctr-dplanted.json" "$TMP"/ctr-desc/* 2>&1)" == "$(_kbc_descs "$TMP/ctr-dplanted.json" "$TMP"/ctr-desc/* 2>&1)" ]] && echo true || echo false)"
# description.derived_tags: the PCRE reader's tags equal kbcard's, description by description.
mkdir -p "$TMP/ctr-dtag"
_cdt() { printf '%s' "$2" > "$TMP/ctr-dtag/$1"; }
_cdt 01 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator, chat 2026-10-29: "x"'
_cdt 02 $'S.\nTechnical notes (for agents)\n**IMPACT:** requested\n> - **Requested  by:** The   Operator, chat'
_cdt 03 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: sola-pm: "the operator may want this"'
_cdt 04 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operators-team'
_cdt 05 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator-bot'
_cdt 06 $'S.\nTechnical notes (for agents)\nIMPACT: RUNTIME\nREQUESTED BY: operator'
_cdt 07 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: sola-pm\nREQUESTED BY: operator'
_cdt 08 $'S.\r\nTechnical notes (for agents)\r\nIMPACT: REQUESTED\r\nREQUESTED BY: operator\r\n'
_cdt 09 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY:\nREQUESTED BY: operator'
_cdt 10 $'IMPACT: REQUESTED\nREQUESTED BY: theoperator'
_cdt 11 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator (via sola-pm), chat'
_cdt 12 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\'s PM, chat'
_cdt 13 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\xe2\x80\x99s PM, chat'
_cdt 14 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator.bot'
_cdt 15 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator/sola-pm'
_kbc_dtags() {    # <rules> <file>...
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; shift 2
             for f in "$@"; do
                 d="$(cat "$f"; printf x)"; d="${d%x}"
                 _kbc_derived_tags probe "$d" 2>/dev/null || { echo "rc:$?"; continue; }
                 echo "${_KBC_DERIVED:--}"
             done' _ "$BIN" "$@"
}
_bdt="$(_kbc_dtags "$RULES" "$TMP"/ctr-dtag/* 2>&1)"
eq "derived tags: the PCRE reader's tags equal kbcard's" "$_bdt" "$(perl "$TMP/ctr-reader.pl" derived "$RULES" "$TMP"/ctr-dtag/* 2>&1)"
eq "  control: kbcard tags exactly the operator cases (1, 2, 8, 9, 11)" "1 2 8 9 11" \
   "$(printf '%s\n' "$_bdt" | awk '$0 == "operator-directed" {printf "%s%d", (n++ ? " " : ""), NR}')"
# The planted control: a [\\.] in word_end_ere means "neither backslash nor dot" to kbcard's
# POSIX engine and "not a dot" to PCRE, and a backslash after the word tells them apart.
_cdt 16 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\\x'
jq '.description.derived_tags[0].word_end_ere = "([^\\.]|$)"' "$RULES" > "$TMP/ctr-tplanted.json"
eq "  control: …and with a planted [\\.] in word_end_ere the two readers DISAGREE" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" derived "$TMP/ctr-tplanted.json" "$TMP"/ctr-dtag/* 2>&1)" == "$(_kbc_dtags "$TMP/ctr-tplanted.json" "$TMP"/ctr-dtag/* 2>&1)" ]] && echo true || echo false)"
unset -f _ere_all _kbc_titles _kbc_descs _cd _cdt _kbc_dtags
unset _bdt
unset _bs_hit _pt _bt _pd _bd

_fresh_home
# dev (the default board): the title rules ON (no KB_TITLE_BAR declared — the product default), filing bar OFF so the
# title legs are about titles. dbar: the filing bar + D1 ON. The rest are the opt-out spellings, a
# board with native card types (for `type:`), and a tag-typed board.
KB_STUB_TITLE_BAR='' kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_board_config toff 43 'export KB_STAGE_BACKLOG=48'                                    # KB_TITLE_BAR=off
KB_STUB_TITLE_BAR=Off kb_stub_board_config todd 44 'export KB_STAGE_BACKLOG=48'              # not exactly `off`
KB_STUB_TITLE_BAR='' KB_STUB_MINT_BAR='' kb_stub_board_config dbar 45 'export KB_STAGE_BACKLOG=48'
KB_STUB_TITLE_BAR='' kb_stub_board_config native 46 'export KB_STAGE_BACKLOG=48' 'export KB_TYPE_FR=21'
KB_STUB_TITLE_BAR='' kb_stub_board_config tagmode 47 'export KB_STAGE_BACKLOG=48' 'export KB_TYPE_FR=21' 'export KB_TYPING_MODE=tags'
kb_stub_install
PT_CARD='{"data":{"id":606,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[],"payload":{}}}'
PT_FIELDS='{"data":[{"id":122,"key":"component","label":"Component","type":"multi_select","options":[{"value":"plugin"},{"value":"bridge"},{"value":"toolkit"},{"value":"docs"},{"value":"ci"},{"value":"process"}]},{"id":123,"key":"risk","label":"Risk","type":"enum","options":[{"value":"routine"},{"value":"reserved"}]},{"id":124,"key":"origin","label":"Origin","type":"string","options":null}]}'
export PT_CARD PT_FIELDS
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "POST "*/tasks.json)                    printf '201\n%s' "$PT_CARD" ;;
        "PATCH "*/tasks/606.json)               printf '200\n%s' "$PT_CARD" ;;
        "GET "*/tasks/606.json*)                printf '200\n%s' "$PT_CARD" ;;
        "PATCH "*/tasks/60[78].json)            printf '200\n%s' "$PT_CARD" ;;
        "GET "*/tasks/607.json*)                printf '200\n%s' "$(jq -c '.data.id = 607 | .data.tags = ["a","b"]' <<<"$PT_CARD")" ;;
        "GET "*/tasks/608.json*)                printf '200\n%s' "$(jq -c '.data.id = 608 | .data.tags = ["a","operator-directed"]' <<<"$PT_CARD")" ;;
        "GET "*/boards/42/custom_fields.json*)  printf '200\n%s' "$PT_FIELDS" ;;
        "GET "*/boards/43/custom_fields.json*)  printf '200\n%s' '{"data":[]}' ;;
    esac
}
export -f kb_stub_route
# pt <label> <want-rc> <args…> — one kbcard call; a pass is exactly one write, a refusal NO request.
pt() {
    local label="$1" want="$2"; shift 2
    kbc "$@"
    if [[ "$want" == 0 ]]; then
        eq "$label → rc 0, one write" "0|1" "$rc|$(( $(kb_stub_count POST /tasks.json) + $(kb_stub_count PATCH /tasks/606.json) ))"
    else
        eq "$label → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
    fi
}
PC=(create-card --type fr)
T80="$(printf 'a%.0s' {1..80})"

echo "-- T1: at most 80 characters --"
pt "an 81-character title is refused" 2 "${PC[@]}" --name "${T80}b"
eq "  …naming T1, the length and the fix" "true|true" \
   "$(has 'T1 (at most 80 characters): the title is 81 characters, over the limit of 80' "$err")|$(has 'shorten it' "$err")"
pt "  control: an 80-character title is written" 0 "${PC[@]}" --name "$T80"
pt "  control: the limit is counted after the trim (80 + padding)" 0 "${PC[@]}" --name "  $T80  "
pt "  control: the limit counts characters, not bytes (80 × é)" 0 "${PC[@]}" --name "$(printf '\xc3\xa9%.0s' {1..80})"

echo "-- T2: no file path --"
pt "docs/SPRINT.md in a title is refused" 2 "${PC[@]}" --name 'Update docs/SPRINT.md for the new sprint'
eq "  …naming T2 and the token" "true" "$(has 'T2 (no file path): docs/SPRINT.md' "$err")"
eq "  …with the token cut out of a suggested title" "true" "$(has 'suggested title: Update for the new sprint' "$err")"
eq "  …and the token as a technical-notes line" "true" "$(has 'technical notes line (paste it below the description'"'"'s Technical notes divider): docs/SPRINT.md' "$err")"
pt "a bare file name (README.md) is refused" 2 "${PC[@]}" --name 'Rewrite README.md'
pt "a ~/ path is refused" 2 "${PC[@]}" --name 'Clean up ~/worktrees'
pt "  control: the same idea in plain words is written" 0 "${PC[@]}" --name 'Update the sprint plan for the new sprint'
pt "  control: and/or and a 50/50 split are not paths" 0 "${PC[@]}" --name 'Pick one and/or the other, a 50/50 split'

echo "-- T3: no code identifier --"
pt "\`foo\` in a title is refused" 2 "${PC[@]}" --name 'Explain `foo` to readers'
eq "  …naming T3 and the token" "true" "$(has 'T3 (no code identifier): `foo`' "$err")"
pt "a snake_case word is refused" 2 "${PC[@]}" --name 'Rename kb_board_keys'
pt "a --flag is refused" 2 "${PC[@]}" --name 'Add a --quiet option'
pt "a \$VAR is refused" 2 "${PC[@]}" --name 'Honour $HOME everywhere'
pt "a call() is refused" 2 "${PC[@]}" --name 'Speed up render() calls'
pt "  control: a hyphenated word is not a flag" 0 "${PC[@]}" --name 'Make the read-only mode faster'

echo "-- T4: no card, PR, issue or DL number --"
pt "card#11140 in a title is refused" 2 "${PC[@]}" --name 'Follow up on card#11140'
eq "  …naming T4 and the token" "true" "$(has 'T4 (no card, PR, issue or DL number): card#11140' "$err")"
pt "DL-0288 is refused" 2 "${PC[@]}" --name 'Close DL-0288'
pt "PR 12 is refused (any case)" 2 "${PC[@]}" --name 'Land pr 12 first'
pt "#123 is refused" 2 "${PC[@]}" --name 'Fix the #123 crash'
pt "  control: a #1 ranking is not a reference" 0 "${PC[@]}" --name 'Make search the #1 priority'

echo "-- T5: no leading [...] prefix --"
pt "[fw] x is refused" 2 "${PC[@]}" --name '[fw] x'
eq "  …naming T5 and pointing at --component" "true|true" "$(has 'T5 (no leading [...] prefix): [fw]' "$err")|$(has '--component' "$err")"
pt "  control: brackets later in the title are fine" 0 "${PC[@]}" --name 'Show the [draft] label on cards'

echo "-- T6: no WORD: prefix from the closed list, no process jargon --"
pt "CLASS: x is refused" 2 "${PC[@]}" --name 'CLASS: x'
eq "  …naming T6 and the token" "true" "$(has 'T6 (no WORD: prefix and no process jargon): CLASS:' "$err")"
pt "uppercase SECURITY: is refused" 2 "${PC[@]}" --name 'SECURITY: tokens leak into logs'
pt "  control: Security: is the one allowed prefix" 0 "${PC[@]}" --name 'Security: tokens leak into logs'
pt "selftest jargon is refused" 2 "${PC[@]}" --name 'Add a selftest for search'
pt "rc 2 jargon is refused" 2 "${PC[@]}" --name 'Exit with rc 2 on a bad flag'
pt "  control: a release candidate (RC1) is not rc N" 0 "${PC[@]}" --name 'Ship the RC1 build'
pt "  control: rc N is case-sensitive, so RC 2 passes" 0 "${PC[@]}" --name 'Ship RC 2 to testers'

echo "-- several rules at once: one refusal names them all --"
pt "a title breaking T2, T3 and T4" 2 "${PC[@]}" --name 'Fix `x` in docs/a.md for card#5'
eq "  …names each rule once" "true|true|true" "$(has '  T2 (' "$err")|$(has '  T3 (' "$err")|$(has '  T4 (' "$err")"
eq "  …and one notes line carries every token" "true" "$(has 'divider): docs/a.md, `x`, card#5' "$err")"

echo "-- --name-file is the same text, and patch --name is held to the same rules --"
printf 'Follow up on card#11140\n' > "$TMP/pt-name.txt"
pt "create-card --name-file with a card number" 2 "${PC[@]}" --name-file "$TMP/pt-name.txt"
pt "patch --name with a card number" 2 patch --task 606 --name 'Follow up on card#11140'
eq "  …in the patch verb's own words" "true" "$(has 'kbcard: patch: the title breaks the plain-language card rules' "$err")"
pt "patch --name-file with a card number" 2 patch --task 606 --name-file "$TMP/pt-name.txt"
pt "  control: patch --name with a plain title is written" 0 patch --task 606 --name 'Follow up on the sprint plan'
pt "  control: patch --column reads no title, so an old card is never refused" 0 patch --task 606 --column backlog

echo "-- the opt-out is the board env's, exactly 'off' --"
pt "KB_TITLE_BAR=off: the refused title is written" 0 --board toff "${PC[@]}" --name 'Follow up on card#11140'
pt "KB_TITLE_BAR=Off (not exactly 'off') stays ON" 2 --board todd "${PC[@]}" --name 'Follow up on card#11140'
eq "  …and WARNS that the value is not the opt-out" "true" "$(has "KB_TITLE_BAR='Off'" "$err")"
export KB_TITLE_BAR=off
pt "an exported KB_TITLE_BAR=off does not opt a board out" 2 "${PC[@]}" --name 'Follow up on card#11140'
unset KB_TITLE_BAR

echo "-- D1: the description layout (with the filing bar ON) --"
DB=(--board dbar create-card --type fr --name 'A plain title')
pt "a description with no divider is refused" 2 "${DB[@]}" --description $'what broke\nIMPACT: RUNTIME'
eq "  …naming the missing divider and D1" "true|true" \
   "$(has "the description has no 'Technical notes (for agents)' line" "$err")|$(has 'D1 (README.md § Plain-language card text)' "$err")"
pt "IMPACT: above the divider is refused" 2 "${DB[@]}" --description $'what broke\nIMPACT: RUNTIME\nTechnical notes (for agents)\nsrc: x'
eq "  …saying it sits above" "true" "$(has "the IMPACT line sits above the 'Technical notes (for agents)' line" "$err")"
pt "a divider with nothing above it is refused" 2 "${DB[@]}" --description $'\n  \nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "  …saying there is no plain-language text above it" "true" "$(has 'no plain-language text above' "$err")"
pt "  control: summary, divider, IMPACT below is written" 0 "${DB[@]}" --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
pt "  control: a decorated divider (## …:) counts" 0 "${DB[@]}" --description $'what broke\n\n## **Technical notes (for agents):**\nIMPACT: RUNTIME'
pt "  control: a divider with a closing ## counts" 0 "${DB[@]}" --description $'what broke\n\n## Technical notes (for agents) ##\nIMPACT: RUNTIME'
pt "patch --description is held to D1 too" 2 --board dbar patch --task 606 --description $'what broke\nIMPACT: RUNTIME'
eq "  …in the patch verb's own words" "true" "$(has 'kbcard: patch: the description has no' "$err")"
pt "  control: patch --description with the layout is written" 0 --board dbar patch --task 606 --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'

echo "-- tags are for filtering --"
pt "--tags owner:a/b is refused" 2 "${PC[@]}" --name 'A plain title' --tags owner:a/b
eq "  …naming the tag and where the data belongs" "true|true" "$(has "'owner:a/b' is a data tag" "$err")|$(has 'assignee' "$err")"
pt "a padded data tag in a list is refused" 2 "${PC[@]}" --name 'A plain title' --tags 'ok, idem:k1'
pt "patch --add-tags related:x is refused" 2 patch --task 606 --add-tags related:x
pt "patch --tags design:y is refused" 2 patch --task 606 --tags design:y
pt "  control: a filtering tag is written" 0 "${PC[@]}" --name 'A plain title' --tags needs-review
pt "  control: --remove-tags owner:a/b is written (it is how a card moves off one)" 0 patch --task 606 --remove-tags owner:a/b
pt "type: is refused on a board with a native card type" 2 --board native "${PC[@]}" --name 'A plain title' --tags type:bug
eq "  …naming the env key and --type" "true|true" "$(has 'KB_TYPE_FR' "$err")|$(has 'use --type' "$err")"
pt "  control: type: is written on a tag-typed board" 0 --board tagmode "${PC[@]}" --name 'A plain title' --tags type:bug
pt "  control: type: is written where no native type is mapped" 0 "${PC[@]}" --name 'A plain title' --tags type:bug
kbc --board native create-card --type bug --name 'A plain title'
eq "  …and the type: tag create-card adds itself (an alias with no native id) is not refused" "0|true" \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq -c '.tags | index("type:bug") != null')"

echo "-- --component / --risk are checked against the board's option sets --"
kbc "${PC[@]}" --name 'A plain title' --risk nonsense
eq "--risk nonsense → rc 2, the field read only, NO write" "2|1|0" "$rc|$(kb_stub_count GET /boards/42/custom_fields.json)|$(kb_stub_count POST /tasks.json)"
eq "  …naming the value and the option set" "true" "$(has "'nonsense' is not an option of the 'risk' field on board 42 — its options are: routine, reserved" "$err")"
kbc "${PC[@]}" --name 'A plain title' --risk routine --component plugin,docs
eq "  control: --risk routine --component plugin,docs → rc 0, one read, one POST" "0|1|1" \
   "$rc|$(kb_stub_count GET /boards/42/custom_fields.json)|$(kb_stub_count POST /tasks.json)"
eq "  …the enum as a string and the multi_select as an array" '{"component":["plugin","docs"],"risk":"routine"}' \
   "$(kb_stub_bodies POST /tasks.json | jq -c '.payload | {component, risk}')"
kbc "${PC[@]}" --name 'A plain title' --component plugin,web
eq "--component with one unknown member → rc 2, no write, naming it" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has "'web' is not an option" "$err")"
kbc "${PC[@]}" --name 'A plain title' --risk routine,reserved
eq "--risk with two values on an enum → rc 2, no write" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has 'takes ONE value' "$err")"
kbc --board toff "${PC[@]}" --name 'A plain title' --risk routine
eq "--risk on a board with no risk field → rc 2, no write" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has "board 43 has no 'risk' custom field" "$err")"
kbc patch --task 606 --component bridge
eq "patch --component bridge → rc 0, written as the payload key" "0|[\"bridge\"]" "$rc|$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.payload.component')"
kbc patch --task 606 --risk nonsense
eq "patch --risk nonsense → rc 2, no PATCH" "2|0" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
pt "  and no field read at all when neither flag is passed" 0 "${PC[@]}" --name 'A plain title'
eq "  …(zero reads of the field set)" "0" "$(kb_stub_count GET /boards/42/custom_fields.json)"

echo "-- title-check / description-check: the same checks, no request, no token --"
kbc title-check --name 'Follow up on card#11140'
eq "title-check on a refused title → rc 2, NO request, the same refusal" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'T4 (no card, PR, issue or DL number): card#11140' "$err")"
eq "  …saying it was a dry run" "true" "$(has 'this was a dry run; no request is ever sent.' "$err")"
kbc title-check --name 'Follow up on the sprint plan'
eq "  control: title-check on a plain title → rc 0, NO request" "0|0|true" "$rc|$(kb_stub_total)|$(has 'passes' "$err")"
kbc --board toff title-check --name 'Follow up on card#11140'
eq "title-check on an opted-out board → rc 0, says so" "0|true" "$rc|$(has 'KB_TITLE_BAR=off' "$err")"
kbc --board dbar description-check --description $'what broke\nIMPACT: RUNTIME'
eq "description-check with no divider → rc 2, NO request" "2|0|true" "$rc|$(kb_stub_total)|$(has "no 'Technical notes (for agents)' line" "$err")"
kbc --board dbar description-check --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "  control: description-check on the layout → rc 0" "0|0" "$rc|$(kb_stub_total)"
kbc title-check
eq "title-check with no text → rc 2 naming the flags" "2|true" "$rc|$(has 'title-check requires --name' "$err")"
# No token: the dry runs read the board env only. With the token file gone, create-card cannot load
# its config at all, and title-check still answers.
mv "$KB_STUB_TOKEN_FILE" "$TMP/token.away"
kbc title-check --name 'Follow up on the sprint plan'
eq "title-check with the token file gone → rc 0" "0" "$rc"
kbc "${PC[@]}" --name 'Follow up on the sprint plan'
eq "  control: create-card with the token file gone → rc 2 (it needs the token)" "2|true" "$rc|$(has 'token file not readable' "$err")"
mv "$TMP/token.away" "$KB_STUB_TOKEN_FILE"

echo "-- the refusals come from the rule file --"
# A kbcard beside an EDITED rule file: T1 at 20 and a new T6 prefix. The real file accepts both
# titles below, the edited one refuses them — so the limit and the list are read, not restated.
RE_BIN="$TMP/rules-edit/kbcard"; mkdir -p "$TMP/rules-edit"
cp "$(readlink -f "$BIN")" "$RE_BIN"; cp "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" "$TMP/rules-edit/"
jq '(.title.rules[] | select(.id == "T1") | .checks[0].limit) = 20
    | (.title.rules[] | select(.id == "T6") | .checks[0].values) += ["WIBBLE:"]' "$RULES" > "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A title of thirty characters' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with T1 set to 20 in the file, a 28-character title → rc 2 naming the new limit" "2|true|0" "$rc|$(has 'over the limit of 20' "$err")|$(kb_stub_total)"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'WIBBLE: a plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with WIBBLE: added to T6 in the file → rc 2 naming it" "2|true" "$rc|$(has 'T6 (no WORD: prefix and no process jargon): WIBBLE:' "$err")"
pt "  control: the real file accepts the 28-character title" 0 "${PC[@]}" --name 'A title of thirty characters'
pt "  control: the real file accepts WIBBLE:" 0 "${PC[@]}" --name 'WIBBLE: a plain title'
rm -f "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "a kbcard with no rule file beside it → rc 2, NO request, naming the file" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'the card-text rule file is not readable' "$err")"
jq '.schema_version = 2' "$RULES" > "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "a rule file of another schema_version → rc 2, NO request" "2|0|true" "$rc|$(kb_stub_total)|$(has 'is not a schema_version 1' "$err")"

echo "-- a mistake anywhere in the rule file refuses; it never switches a rule off --"
# rf <jq filter> <args…> — one call of a kbcard beside the shipped rule file edited by the filter.
rf() {
    jq "$1" "$RULES" > "$TMP/rules-edit/_card-text-rules.json"; shift
    BIN="$RE_BIN" kbc "$@"
}
# rf_bad <label> <jq filter> <the message's part> <args…>
rf_bad() {
    local label="$1" edit="$2" want="$3"; shift 3
    rf "$edit" "$@"
    eq "$label → rc 2, NO request, naming the file and the entry" "2|0|true|true" \
       "$rc|$(kb_stub_total)|$(has "$TMP/rules-edit/_card-text-rules.json has a mistake in it" "$err")|$(has "$want" "$err")"
}
RF_DESC=$'Summary.\n\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator, 2026-10-29'
RF_NOVALUES='del(.title.rules[5].checks[0].values)'
rf_bad "a prefix rule without values, title-check" "$RF_NOVALUES" \
    'title.rules[5].checks[0].values must be of type array, not null' title-check --name 'CLASS: a plain title'
rf_bad "a prefix rule without values, create-card with a forbidden title" "$RF_NOVALUES" \
    'title.rules[5].checks[0].values must be of type array, not null' "${PC[@]}" --name 'CLASS: a plain title'
rf_bad "no refused_prefixes, create-card with an owner: tag" 'del(.tags.refused_prefixes)' \
    'tags.refused_prefixes must be of type array, not null' "${PC[@]}" --name 'A plain title' --tags owner:a/b
rf_bad "leading_words as text, patch with a description that earns the tag" \
    '.description.derived_tags[0].leading_words = "OPERATOR"' \
    'description.derived_tags[0].leading_words must be of type array, not string' patch --task 607 --description "$RF_DESC"
rf_bad "two mistakes" 'del(.tags.refused_prefixes) | .title.rules = 5' \
    'title.rules must be of type array, not number; tags.refused_prefixes must be' "${PC[@]}" --name 'A plain title'
# The right type, and still a rule that would be skipped or applied wrongly.
while IFS='~' read -r edit want; do
    rf_bad "$edit" "$edit" "$want" "${PC[@]}" --name 'A plain title'
done <<'CASES'
.title.rules[1].checks[0].kind = "eer"~title.rules[1].checks[0].kind is "eer", not one of: max_length, prefix, ere
.title.rules[1].checks[0].boundary = "wrod"~title.rules[1].checks[0].boundary is "wrod", not one of: word, start, none
.title.rules[1].checks[0].ere = "(a"~title.rules[1].checks[0].ere is not a valid pattern
.title.rules[0].checks[0].limit = 80.5~title.rules[0].checks[0].limit must be a whole number
.title.rules[1].checks[0].ere = "a\nb"~title.rules[1].checks[0].ere must not contain a line break
.description.line_lead_ere = "[[:space:]*_>#-]*"~description.line_lead_ere must start with ^
.description.line_trail_ere = "[[:space:]*_:#]*"~description.line_trail_ere must end with $
.description.filing_bar.value_ere = ""~description.filing_bar.value_ere must not be empty
.description.filing_bar.kinds[0].kind = "Runtime"~description.filing_bar.kinds[0].kind must be written with only capital letters
.description.filing_bar.kinds[2] |= (.require_line = .requires_line | del(.requires_line))~description.filing_bar.kinds[2] has requires_text without requires_line
.description.derived_tags[0].kind = "REQUEST"~description.derived_tags[0].kind is "REQUEST", not one of: RUNTIME
.description.derived_tags[0].leading_words = ["operator"]~description.derived_tags[0].leading_words[0] must be written with only capital letters
.description.derived_tags[0].leading_words = []~description.derived_tags[0].leading_words must not be empty
.description.rules[0].id = "D2"~description.rules must have exactly one entry with the id D1
CASES
# Every entry of the shipped file in turn, one per list, given a wrong type. What is accepted must be
# exactly what no reader uses, so a key added to the file is checked or listed here.
RF_SWEEP="$(jq -c '. as $r | [paths] | unique_by(map(if type == "number" then "[]" else . end))[] | . as $p
                   | {at: (map(if type == "number" then "[]" else . end) | join(".")),
                      file: ($r | setpath($p; if getpath($p) | type == "object" then [] else {} end))}' "$RULES")"
RF_ACCEPTED="$(while IFS= read -r _rf; do
        jq -c .file <<<"$_rf" > "$TMP/rf-sweep.json"
        if ( KBC_TEXT_RULES="$TMP/rf-sweep.json"; _KBC_RULES=""; _kbc_rules 2>/dev/null ); then jq -r .at <<<"$_rf"; fi
    done <<<"$RF_SWEEP" | LC_ALL=C sort | tr '\n' ' ')"
eq "every entry a reader uses is refused with a wrong type; only these are not looked at" \
   "about description.rules.[].summary tags.summary title.rules.[].checks.[].what twin.stop_words.[] " "$RF_ACCEPTED"
eq "  control: the sweep reached the nested entries" "true" "$(has 'derived_tags.[].leading_words.[]' "$RF_SWEEP")"

rf . "${PC[@]}" --name 'A plain title'
eq "  control: the shipped file → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
rf '.comment = 1 | .title.comment = [] | .title.rules[0].comment = "why" | .tags.refused_prefixes[0].comment = {}' \
    "${PC[@]}" --name 'A plain title'
eq "keys no reader knows → accepted" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
rf 'del(.twin, .description.derived_tags)' patch --task 606 --name 'A plain title'
eq "an older file without the twin and derived_tags sections → patch still works" "0|1" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
rf "$RF_NOVALUES" patch --task 606 --column backlog
eq "a mistake in the file, and a patch that writes no text or tag → rc 0, one PATCH" "0|1" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
rf "$RF_NOVALUES" list
eq "a mistake in the file, and list → rc 0, nothing said about the file" "0|false" "$rc|$(has 'has a mistake in it' "$err")"
rf "$RF_NOVALUES" --board toff title-check --name 'CLASS: a plain title'
eq "a mistake in the file, and title-check on a board with KB_TITLE_BAR=off → rc 0" "0" "$rc"
unset -f rf rf_bad
unset RF_DESC RF_NOVALUES RF_SWEEP RF_ACCEPTED _rf

# THE CONTROL for "NO request": with the title bar's `return 2` removed, the same refused title
# reaches the wire — so the zero-request refusals above are the bar's.
_rmut title-bar 's/^    _kbc_title_bar create-card "\$name" || return 2$/    _kbc_title_bar create-card "$name" || :/' TB_MUT
kb_stub_reset; rc=0; "$TB_MUT" "${PC[@]}" --name 'Follow up on card#11140' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the title bar's return, the same call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
_rmut tag-guard 's/^    _kbc_tag_guard --tags "\$tags" || return 2$/    _kbc_tag_guard --tags "$tags" || :/' TG_MUT
kb_stub_reset; rc=0; "$TG_MUT" "${PC[@]}" --name 'A plain title' --tags owner:a/b </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the tag guard's return, --tags owner:a/b is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
echo "-- a description that says the operator asked for the card earns the operator-directed tag --"
# README.md § Plain-language card text owns the rule; description.derived_tags of the rule file is
# its data. dbar has the filing bar ON, dev has it OFF, and the tag follows the text on both.
OD_TN=$'What it is, in plain words.\n\nTechnical notes (for agents)\nIMPACT: REQUESTED\n'
OD_OP="${OD_TN}"'REQUESTED BY: operator, chat 2026-10-29: "add it"'
_od_tags() { kb_stub_bodies "$1" "$2" | jq -c '.tags'; }
kbc --board dbar create-card --type fr --name 'A plain title' --description "$OD_OP"
eq "REQUESTED BY: operator, … → the card is created with the tag" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
eq "  …and says so, and why" "true" \
   "$(has "kbcard: create-card: the card gets the tag 'operator-directed', because the description says the operator asked for this card (IMPACT is REQUESTED and the REQUESTED BY line starts with \"operator\")" "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'**REQUESTED BY:** The operator, chat 2026-10-29: "add it"'
eq "REQUESTED BY: The operator, … (emphasised, any case) → tagged" '0|["type:fr","operator-directed"]|true' \
   "$rc|$(_od_tags POST /tasks.json)|$(has 'starts with "the operator"' "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: sola-pm, chat 2026-10-29: "the operator may want this"'
eq "REQUESTED BY: sola-pm, …: \"the operator may want this\" → no tag, nothing said" '0|["type:fr"]|false' \
   "$rc|$(_od_tags POST /tasks.json)|$(has 'operator-directed' "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operators-team, 2026-10-29'
eq "REQUESTED BY: operators-team → no tag (operator must end at a word boundary)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operator-bot, 2026-10-29'
eq "REQUESTED BY: operator-bot → no tag (a - continues the word)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"$'REQUESTED BY: sola-pm, 2026-10-29\nREQUESTED BY: operator, 2026-10-29'
eq "the first REQUESTED BY line decides: sola-pm first → no tag" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "IMPACT: RUNTIME with no such line → no tag" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME\nREQUESTED BY: operator, 2026-10-29'
eq "IMPACT: RUNTIME beside a REQUESTED BY: operator line → no tag (the kind decides)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --tags 'x, operator-directed' --description "$OD_OP"
eq "the caller already passes --tags operator-directed → it appears once" '0|1' \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq '[.tags[] | select(test("operator-directed"))] | length')"
_rmut od-dedupe 's/^    extra="\$(_kbc_tags_missing "\$tags" "\$_KBC_DERIVED")"$/    extra="$_KBC_DERIVED"/' OD_MUT
kb_stub_reset; rc=0; "$OD_MUT" --board dbar create-card --type fr --name 'A plain title' --tags 'x, operator-directed' \
    --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the dedupe, the same call sends it twice" '0|2' \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq '[.tags[] | select(test("operator-directed"))] | length')"
kbc create-card --type fr --name 'A plain title' --description "$OD_OP"
eq "KB_MINT_BAR=off (board dev) → still tagged" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar patch --task 607 --description "$OD_OP"
eq "patch --description adding the line on a card tagged a,b → a,b,operator-directed" '0|["a","b","operator-directed"]|1' \
   "$rc|$(_od_tags PATCH /tasks/607.json)|$(kb_stub_count GET /tasks/607.json)"
eq "  …and says so" "true" "$(has "kbcard: patch: the card gets the tag 'operator-directed'" "$err")"
kbc --board dbar patch --task 608 --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "patch --description without the line on a card that has the tag → tags untouched (no tag write, no read)" '0|null|0' \
   "$rc|$(_od_tags PATCH /tasks/608.json)|$(kb_stub_count GET /tasks/608.json)"
kbc --board dbar patch --task 608 --tags c --description "$OD_OP"
eq "patch --tags c with the line → c, the kept tags, then operator-directed" '0|["c","operator-directed"]' "$rc|$(_od_tags PATCH /tasks/608.json)"
kbc --board dbar patch --task 607 --add-tags c --description "$OD_OP"
eq "patch --add-tags c with the line → it rides add_tags, no read, no tags replace" '0|["c","operator-directed"]|null|0' \
   "$rc|$(kb_stub_bodies PATCH /tasks/607.json | jq -c '.add_tags')|$(_od_tags PATCH /tasks/607.json)|$(kb_stub_count GET /tasks/607.json)"
kbc --board dbar patch --task 608 --remove-tags operator-directed --description "$OD_OP"
eq "patch --remove-tags operator-directed with the line → the removal wins, said once" '0|null|["operator-directed"]|1' \
   "$rc|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '.add_tags')|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '.remove_tags')|$(printf '%s\n' "$err" | command grep -c 'operator-directed')"
# The board trims each tag before it compares two, so a blank-padded spelling is the same tag.
_od_pad() {   # <bin> — the three padded spellings, one line each: remove_tags+add_tags, tags, add_tags
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 608 --remove-tags 'triaged, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '[.add_tags, .remove_tags]')"
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 608 --tags 'x, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(_od_tags PATCH /tasks/608.json)"
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 607 --add-tags 'c, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(kb_stub_bodies PATCH /tasks/607.json | jq -c '.add_tags')"
}
_odp="$(_od_pad "$BIN")"
eq "patch --remove-tags 'triaged, operator-directed' with the line → the removal wins: not in add_tags beside remove_tags" \
   '0|[null,["triaged"," operator-directed"]]' "$(sed -n 1p <<<"$_odp")"
eq "patch --tags 'x, operator-directed' with the line → the tag is sent once" '0|["x"," operator-directed"]' "$(sed -n 2p <<<"$_odp")"
eq "patch --add-tags 'c, operator-directed' with the line → the tag is sent once" '0|["c"," operator-directed"]' "$(sed -n 3p <<<"$_odp")"
_rmut od-trim 's/^        \[\[ "\$(_kbc_trim_blank "\$m")" == "\$want" \]\] && return 0$/        [[ "$m" == "$want" ]] \&\& return 0/' OD_MUT
eq "  control: WITHOUT _kbc_tag_listed's trim, all three send the padded tag beside the plain one" \
   '0|[["operator-directed"],["triaged"," operator-directed"]] 0|["x"," operator-directed","operator-directed"] 0|["c"," operator-directed","operator-directed"]' \
   "$(_od_pad "$OD_MUT" | tr '\n' ' ' | sed 's/ $//')"
for _odw in "operator's PM" $'operator\xe2\x80\x99s PM' operator.bot operator/sola-pm; do
    kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}REQUESTED BY: $_odw, 2026-10-29"
    eq "REQUESTED BY: $_odw → no tag (the word ends only at a blank, , ; : ( or the line's end)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
done
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operator (via sola-pm), 2026-10-29'
eq "REQUESTED BY: operator (via sola-pm) → tagged" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar patch --task 607 --column backlog
eq "  control: a patch writing no description reads no tag rule" '0|null' "$rc|$(_od_tags PATCH /tasks/607.json)"
# The rule is the file's: a kbcard beside an edited copy tags what that copy says.
OD_BIN="$TMP/od-edit/kbcard"; mkdir -p "$TMP/od-edit"
cp "$(readlink -f "$BIN")" "$OD_BIN"; cp "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" "$TMP/od-edit/"
jq '.description.derived_tags[0] |= (.tag = "planted-tag" | .leading_words = ["SOLA-PM"])' "$RULES" > "$TMP/od-edit/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$OD_BIN" --board dbar create-card --type fr --name 'A plain title' \
    --description "${OD_TN}"'REQUESTED BY: sola-pm, 2026-10-29' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with the rule file's tag and words edited, the edited rule tags the card" '0|["type:fr","planted-tag"]' "$rc|$(_od_tags POST /tasks.json)"
unset -f _od_tags _od_pad
unset OD_TN OD_OP OD_BIN OD_MUT _odp _odw

unset -f kb_stub_route pt
unset PT_CARD PT_FIELDS PC DB T80 RULES RE_BIN TB_MUT TG_MUT _rf_bad _re _rc _rd_sec _rd_miss _v

_summary "kbcard-text-selftest"
