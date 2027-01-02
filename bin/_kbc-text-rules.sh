# shellcheck shell=bash
# _kbc-text-rules.sh: what `kbcard` holds a card's text to: the title rules, the filing bar and layout of
# the description, the tags it earns, the tags it refuses, and the check for a twin of a new title.
# kbcard sources it from beside itself, and it uses kbcard's functions.
#
# KBC_TEXT_RULES is bin/_card-text-rules.json, found beside kbcard's real path. It is the ONE
# declaration of the title rules, the description layout (D1), the filing bar's IMPACT kinds and the
# refused tag prefixes. Nothing below restates a limit, a list or a pattern, because other writers
# (the bridge's board tools) read the same file. README.md § Plain-language card text owns the schema
# and the matching algorithm.
KBC_TEXT_RULES="$(dirname "${BASH_SOURCE[0]}")/_card-text-rules.json"
_KBC_RULES=""

# _kbc_rules: load the rule file into _KBC_RULES, once per process. rc 2, naming the file, when it
# is missing, unreadable, not a schema_version 1 rule file, or has a mistake in it
# (_kbc_rules_check): a check whose rules cannot be read refuses rather than passing. Call it in
# the verb's own shell, never inside $(…): the load must outlive the call so the helpers below can
# read it.
_kbc_rules() {
    [[ -z "$_KBC_RULES" ]] || return 0
    if [[ ! -r "$KBC_TEXT_RULES" ]]; then
        echo "kbcard: the card-text rule file is not readable: $KBC_TEXT_RULES — it ships in bin/ beside kbcard; reinstall per docs/INSTALL.md §2, or vendor _card-text-rules.json beside kbcard. Nothing was sent." >&2
        return 2
    fi
    local rules_json
    rules_json="$(jq -c 'select(type == "object" and .schema == "agent-board-toolkit/card-text-rules" and .schema_version == 1)' "$KBC_TEXT_RULES" 2>/dev/null)" || rules_json=""
    if [[ -z "$rules_json" ]]; then
        echo "kbcard: $KBC_TEXT_RULES is not a schema_version 1 card-text rule file (schema agent-board-toolkit/card-text-rules) — nothing was sent" >&2
        return 2
    fi
    _kbc_rules_check "$rules_json" || return 2
    _KBC_RULES="$rules_json"
}

# _kbc_rules_check <rules-json>: rc 2, naming every wrong entry, when a value a reader below uses is
# missing, of the wrong type or unusable. The readers rely on it: they take the rules from jq through
# a process substitution, whose failure nobody sees, so a wrong entry there would end the list early.
# README.md § The rule file's schema says what is required. A key no reader uses is not looked at.
# The jq program prints `W<US>message` for a mistake and `P<US>entry<US>pattern` for each pattern
# bash has to compile, because `[[ =~ ]]` treats one that does not compile as no match. A value is
# passed along as {n: its path, v: the value}. For token_ere, which only jq reads, the group count is
# the regex engine's own: `x|<pattern>` always matches "x", and a match lists every group of the
# pattern. One jq cannot compile is left to _kbc_twin_score, which fails on it with jq's message.
_kbc_rules_check() {
    local out kind text ere wrong=""
    out="$(jq -r '
        def get($k): {n: "\(.n).\($k)", v: .v[$k]};
        def wrong($why): "W\u001f\(.n | ltrimstr(".")) \($why)";
        def need($t): (.v | type) as $got | select($got != $t) | wrong("must be of type \($t), not \($got)");
        def object(f): need("object"), (select(.v | type == "object") | f);
        def list(f): need("array"), (select(.v | type == "array") | .n as $n | .v | to_entries[]
                                     | {n: "\($n)[\(.key)]", v: .value} | f);
        def optional(f): select(.v != null) | f;
        # The readers take one line per entry and split it at these two separators.
        def text: need("string"),
                  (select(.v | strings | test("[\n\u001e\u001f]")) | wrong("must not contain a line break or a separator character"));
        def word: text, (select(.v == "") | wrong("must not be empty"));
        def capitals($chars; $what): word, (select(.v | strings | test("[^" + $chars + "]")) | wrong("must be written with only \($what)"));
        def line_label: capitals("A-Z0-9 -"; "capital letters, digits, - and spaces");
        def kind_label: capitals("A-Z0-9-"; "capital letters, digits and -");
        def pattern: word, (select(.v | strings | test("^[^\n\u001e\u001f]+$")) | "P\u001f\(.n | ltrimstr("."))\u001f\(.v)");
        def one_of($all): select(.v | strings | IN($all[]) | not) | wrong("is \(.v | tojson), not one of: \($all | join(", "))");
        def title_check:
            (get("kind") | need("string"), one_of(["max_length", "prefix", "ere"])),
            (if .v.kind == "max_length" then
                get("limit") | need("number"), (select(.v | numbers | tostring | test("[^0-9]")) | wrong("must be a whole number"))
             elif .v.kind == "prefix" then get("values") | list(word)
             elif .v.kind == "ere" then
                (get("ere") | pattern),
                (get("boundary") | need("string"), one_of(["word", "start", "none"])),
                (get("ignore_case") | need("boolean"))
             else empty end);
        def twin:
            (get("summary", "token_ere") | need("string")),
            (get("min_token_length", "min_shared", "min_share_of_union") | need("number")),
            (get("stop_words") | need("array")),
            (get("token_ere")
             | (select(.v | strings | . as $ere | ("x" | match("x|" + $ere))? | .captures != [])
                | wrong("must not have a capture group (write a group as (?:...), and a literal parenthesis as [(])")),
               (select(.v == "") | wrong("must not be empty"))),
            (get("min_share_of_union") | select(.v | numbers | . > 1) | wrong("must be a fraction no greater than 1 (0.3, not 30)"));
        def tag_prefix: object((get("prefix") | word), (get("use_instead") | text));
        [(.description.filing_bar.kinds[])? | .kind?] as $kinds
        | {n: "", v: .}
        | (get("title") | object(get("rules") | list(object(
              (get("id") | word), (get("summary") | text), (get("hint") | optional(text)),
              (get("checks") | list(object(title_check))))))),
          (get("description") | object(
              (get("line_lead_ere") | pattern, (select(.v | strings | test("^[^^]")) | wrong("must start with ^"))),
              (get("line_trail_ere") | pattern, (select(.v | strings | test("[^$]$")) | wrong("must end with $"))),
              (get("filing_bar") | object(
                  (get("label") | line_label),
                  (get("label_space_ere", "label_sep_ere", "kind_end_ere", "value_ere") | pattern),
                  (get("kinds") | list(object(
                      (get("kind") | kind_label),
                      (get("requires_line") | optional(select(.v != "") | line_label)),
                      (get("requires_text") | optional(text)),
                      (select((.v.requires_text // "") != "" and (.v.requires_line // "") == "")
                       | wrong("has requires_text without requires_line"))))))),
              (get("derived_tags") | optional(list(object(
                  (get("tag") | word), (get("summary") | text), (get("line") | line_label),
                  (get("kind") | need("string"), one_of($kinds)),
                  (get("leading_words") | list(line_label), (select(.v == []) | wrong("must not be empty"))),
                  (get("word_end_ere") | pattern))))),
              (get("rules") | list(object((get("id") | word), (select(.v.id == "D1") | get("divider") | word))),
                  (select(.v | arrays | [.[] | objects | select(.id == "D1")] | length != 1)
                   | wrong("must have exactly one entry with the id D1"))))),
          (get("twin") | optional(object(twin))),
          (get("tags") | object(get("refused_prefixes", "refused_on_native_type_boards") | list(tag_prefix)))' <<<"$1")" || {
        echo "kbcard: $KBC_TEXT_RULES could not be checked for mistakes (jq failed above). Nothing was sent." >&2
        return 2
    }
    while IFS=$'\x1f' read -r kind text ere; do
        case "$kind" in
            W) wrong="${wrong:+$wrong; }$text" ;;
            P) kb_ere_match "" "$ere" 2>/dev/null || [[ $? -ne 2 ]] || wrong="${wrong:+$wrong; }$text is not a valid pattern" ;;
        esac
    done <<<"$out"
    [[ -n "$wrong" ]] || return 0
    echo "kbcard: $KBC_TEXT_RULES has a mistake in it, so no card text can be checked against it: $wrong. Correct it (entries in a list are counted from 0, a number is written without quotes, and a type of null means the key is missing), or install the rule file kbcard shipped with (docs/INSTALL.md §2). Nothing was sent." >&2
    return 2
}

# _kbc_bar_state <key> <verb> <what>: rc 0 when the board env switches the named bar OFF, rc 1
# when it is on. Exactly `off` opts out; unset or `on` is on; any other value is on and warned
# about, so a typo never opts a board out. The key is a board key (kb_board_keys_unset), so only
# the board env can set it.
_kbc_bar_state() {
    local key="$1" verb="$2" what="$3" val="${!1:-}"
    case "$val" in
        off) return 0 ;;
        ""|on) return 1 ;;
        *) echo "kbcard: $verb: ⚠ $key='$val' in ${KB_BOARD_ENV:-the board env} is not 'off', the only value that opts out — $what stays ON" >&2; return 1 ;;
    esac
}

# _kbc_desc_rules: load the description patterns of the rule file (README.md § The rule file's
# schema owns how they compose) into the _KBC_D_* globals, once per loaded rule file. Call it in
# the verb's own shell after _kbc_rules, for the reason _kbc_rules gives.
_KBC_D_FOR=""
_kbc_desc_rules() {
    [[ "$_KBC_D_FOR" != "$_KBC_RULES" ]] || return 0
    local k req rtext
    _KBC_D_KINDS=()
    declare -gA _KBC_D_NEED_LINE=() _KBC_D_NEED_TEXT=()
    {
        IFS= read -r _KBC_D_LEAD; IFS= read -r _KBC_D_TRAIL; IFS= read -r _KBC_D_LABEL; IFS= read -r _KBC_D_DIV
        IFS= read -r _KBC_D_LSPACE; IFS= read -r _KBC_D_LSEP; IFS= read -r _KBC_D_KEND; IFS= read -r _KBC_D_VAL
        while IFS=$'\x1f' read -r k req rtext; do
            _KBC_D_KINDS+=("$k"); _KBC_D_NEED_LINE[$k]="$req"; _KBC_D_NEED_TEXT[$k]="$rtext"
        done
    } < <(jq -r '.description | .line_lead_ere, .line_trail_ere, .filing_bar.label,
                  (.rules[] | select(.id == "D1") | .divider),
                  (.filing_bar | .label_space_ere, .label_sep_ere, .kind_end_ere, .value_ere),
                  (.filing_bar.kinds[] | [.kind, (.requires_line // ""), (.requires_text // "")] | join("\u001f"))' <<<"$_KBC_RULES")
    _KBC_D_FOR="$_KBC_RULES"
}

# _kbc_label_re <outvar> <label>: the pattern that opens a <label>: line — the line lead, the
# label with each space widened to label_space_ere, then the separator.
_kbc_label_re() {
    local _lr="$2"
    printf -v "$1" '%s' "${_KBC_D_LEAD}${_lr// /$_KBC_D_LSPACE}${_KBC_D_LSEP}"
}

# _kbc_desc_kind <description>: set _KBC_D_KIND to the kind of the first IMPACT line naming a
# listed kind (empty when none) and _KBC_D_KIND_AT to its line index (-1). Needs _kbc_desc_rules.
_kbc_desc_kind() {
    local LC_ALL=C line up k label_re n=0
    _kbc_label_re label_re "$_KBC_D_LABEL"
    _KBC_D_KIND=""; _KBC_D_KIND_AT=-1
    while IFS= read -r line || [[ -n "$line" ]]; do
        up="${line^^}"
        for k in "${_KBC_D_KINDS[@]}"; do
            kb_ere_match "$up" "${label_re}${k}${_KBC_D_KEND}" || continue
            _KBC_D_KIND="$k"; _KBC_D_KIND_AT=$n; return 0
        done
        n=$((n + 1))
    done <<<"$1"
}

# _kbc_desc_line <description> <label>: set _KBC_D_LINE to the first line (upper-cased) that
# carries a non-empty <label>: value, wherever it sits; rc 1, _KBC_D_LINE empty, when none does.
_kbc_desc_line() {
    local LC_ALL=C line req_re
    _kbc_label_re req_re "$2"
    _KBC_D_LINE=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        kb_ere_match "${line^^}" "${req_re}${_KBC_D_VAL}" && { _KBC_D_LINE="${line^^}"; return 0; }
    done <<<"$1"
    return 1
}

# _kbc_mint_bar <description> [verb] [tail]: the filing bar (README.md § kbcard create-card — the
# filing bar, which owns the rule) and D1 (README.md § Plain-language card text). rc 0 when the
# board env opts out (KB_MINT_BAR=off) or the RESOLVED description carries an `IMPACT: <kind>` line,
# the line its kind requires, and the D1 layout; rc 2 with the refusal otherwise. The vocabulary,
# every pattern and the divider are read from the rule file. It checks that the claim is
# STATED on the card, never that it is true. Lines are matched one at a time because a bash ERE has
# no multi-line anchor; the case fold and the matches run under LC_ALL=C, so `[[:space:]]` is ASCII.
_kbc_mint_bar() {
    local verb="${2:-create-card}" tail="${3:-Nothing was sent.}"
    _kbc_bar_state KB_MINT_BAR "$verb" "the filing bar" && return 0
    _kbc_rules || return 2
    _kbc_desc_rules
    # C locale for the case fold as well as the match: `${line^^}` is locale-aware, and under a
    # Turkish locale `impact` folds to `İMPACT`, which no ASCII label matches.
    # README.md § The rule file's schema owns how the patterns compose; kbcard-text-selftest holds a
    # second reader of that section equal to this one.
    local LC_ALL=C label="$_KBC_D_LABEL" div="$_KBC_D_DIV" lead="$_KBC_D_LEAD" trail="$_KBC_D_TRAIL"
    local line up div_at=-1 text_above="" n=0 have_req="" rest kind kind_at
    _kbc_desc_kind "$1"
    kind="$_KBC_D_KIND"; kind_at=$_KBC_D_KIND_AT
    while IFS= read -r line || [[ -n "$line" ]]; do
        # The divider: the line's text once the lead and trail decoration are cut, in any case.
        up="${line^^}"; rest="$up"
        kb_ere_match "$rest" "$lead" && rest="${rest:${#BASH_REMATCH[0]}}"
        kb_ere_match "$rest" "$trail" && rest="${rest:0:${#rest}-${#BASH_REMATCH[0]}}"
        if [[ "$rest" == "${div^^}" ]]; then
            div_at=$n; break
        elif ! kb_is_blank "$line"; then
            text_above=1
        fi
        n=$((n + 1))
    done <<<"$1"
    if [[ -n "$kind" && -n "${_KBC_D_NEED_LINE[$kind]}" ]]; then
        _kbc_desc_line "$1" "${_KBC_D_NEED_LINE[$kind]}" && have_req=1
    fi
    local kinds="" clauses="" kk
    for kk in "${_KBC_D_KINDS[@]}"; do
        kinds="${kinds:+$kinds | }$kk"
        [[ -z "${_KBC_D_NEED_LINE[$kk]}" ]] || clauses="${clauses:+$clauses, }$kk also needs a '${_KBC_D_NEED_LINE[$kk]}: ${_KBC_D_NEED_TEXT[$kk]}' line"
    done
    local need="the filing bar (README.md § kbcard create-card — the filing bar) needs one line in the description: $label: $kinds${clauses:+ — $clauses}. $tail"
    case "$kind" in
        "") echo "kbcard: $verb: the card's description states no $label line — $need" >&2; return 2 ;;
        *) if [[ -n "${_KBC_D_NEED_LINE[$kind]}" && -z "$have_req" ]]; then
               echo "kbcard: $verb: $label is $kind and no non-empty '${_KBC_D_NEED_LINE[$kind]}:' line is in the description — $need" >&2; return 2
           fi ;;
    esac
    local d1="D1 (README.md § Plain-language card text): write a plain-language summary first, then the line '$div', then the agent detail below it — paths, card numbers and the $label line. $tail"
    if [[ $div_at -lt 0 ]]; then
        echo "kbcard: $verb: the description has no '$div' line — $d1" >&2; return 2
    fi
    if [[ -z "$text_above" ]]; then
        echo "kbcard: $verb: the description has no plain-language text above the '$div' line — $d1" >&2; return 2
    fi
    if [[ $kind_at -lt $div_at ]]; then
        echo "kbcard: $verb: the $label line sits above the '$div' line — move it below. $d1" >&2; return 2
    fi
    return 0
}

# _kbc_derived_tags <verb> <description> [removed_csv]: set _KBC_DERIVED to the comma list of
# tags the rule file's description.derived_tags says this description earns (empty for none),
# and _KBC_DERIVED_NOTE to the lines saying which and why, for the caller to print beside its
# write — a later refusal then says nothing about a tag it never sent. A rule matches when the
# description's IMPACT kind is the rule's `kind` and its first non-empty `line` line's value
# starts with one of `leading_words`, followed by `word_end_ere`. It runs whatever KB_MINT_BAR
# says: the tag follows from the text and refuses nothing. A tag in <removed_csv> (patch
# --remove-tags, compared by _kbc_tag_listed) is the caller's explicit removal and is not added.
# rc 2 when the rule file cannot be used.
_kbc_derived_tags() {
    local verb="$1" desc="$2" removed="${3:-}"
    _KBC_DERIVED=""; _KBC_DERIVED_NOTE=""
    _kbc_rules || return 2
    _kbc_desc_rules
    local LC_ALL=C tag summary kind label words word_end w w_re label_re
    _kbc_desc_kind "$desc"
    [[ -n "$_KBC_D_KIND" ]] || return 0
    while IFS=$'\x1f' read -r tag summary kind label words word_end; do
        [[ "$kind" == "$_KBC_D_KIND" ]] || continue
        _kbc_desc_line "$desc" "$label" || continue
        _kbc_label_re label_re "$label"
        while IFS= read -r w; do
            w_re="${w// /$_KBC_D_LSPACE}"
            kb_ere_match "$_KBC_D_LINE" "${label_re}${w_re}${word_end}" || continue
            if _kbc_tag_listed "$tag" "$removed"; then
                _KBC_DERIVED_NOTE+="kbcard: $verb: $summary, but --remove-tags names '$tag', so it is removed rather than added"$'\n'
            else
                _KBC_DERIVED="${_KBC_DERIVED:+$_KBC_DERIVED,}$tag"
                _KBC_DERIVED_NOTE+="kbcard: $verb: the card gets the tag '$tag', because $summary (IMPACT is $kind and the $label line starts with \"${w,,}\")"$'\n'
            fi
            break
        done <<<"${words//$'\x1e'/$'\n'}"
    done < <(jq -r '.description.derived_tags[]? | [.tag, .summary, .kind, .line, (.leading_words | join("\u001e")), .word_end_ere] | join("\u001f")' <<<"$_KBC_RULES")
}

# _kbc_norm_ws <outvar> <text>: <text> with every run of the six ASCII blanks folded to ONE space
# and the ends trimmed — the working copy the title rules match against, and so the shape of the
# suggested rewrite.
_kbc_norm_ws() {
    local LC_ALL=C _nw="$2"
    _nw="${_nw//[$' \t\r\n\v\f']/ }"
    while [[ "$_nw" == *"  "* ]]; do _nw="${_nw//  / }"; done
    _nw="${_nw# }"; _nw="${_nw% }"
    printf -v "$1" '%s' "$_nw"
}

# _kbc_ere_leftmost <text> <ere> <boundary> <ignore_case>: the LEFTMOST match of one rule pattern, in
# _KBC_TOK (the token) and _KBC_TOK_AT (its byte offset); rc 1 when there is none. <boundary> is the
# rule file's: `word` (no letter, digit or `_` on either side), `start` (at offset 0 only) or `none`.
# Leftmost is what the first match of a PCRE reader of the same file reports. A bash ERE reports no
# offsets, so each offset is tried; the unanchored test before that lets a clean title pass cheaply.
_kbc_ere_leftmost() {
    local LC_ALL=C text="$1" ere="$2" bnd="$3" icase="$4" any tail end="" i n hit=1 was=0
    # The word tail always consumes ONE boundary character, if need be the space appended at the end.
    # With a zero-width `$` alternative, a token that ends in a non-word character (`--x-`) ties with
    # the one a character shorter, and glibc reports the shorter.
    case "$bnd" in
        word)  any="(^|[^A-Za-z0-9_])($ere)([^A-Za-z0-9_]|\$)"; tail="^($ere)[^A-Za-z0-9_]"; end=" " ;;
        start) any="^($ere)"; tail="$any" ;;
        *)     any="($ere)"; tail="^($ere)" ;;
    esac
    shopt -q nocasematch && was=1
    if [[ "$icase" == true ]]; then shopt -s nocasematch; else shopt -u nocasematch; fi
    if [[ "$text" =~ $any ]]; then
        n=${#text}
        for ((i = 0; i < n; i++)); do
            [[ "$bnd" == start && $i -gt 0 ]] && break
            if [[ "$bnd" == word && $i -gt 0 ]] && kb_ere_match "${text:i-1:1}" '^[A-Za-z0-9_]$'; then continue; fi
            if [[ "${text:i}$end" =~ $tail ]]; then _KBC_TOK="${BASH_REMATCH[1]}"; _KBC_TOK_AT=$i; hit=0; break; fi
        done
    fi
    if [[ $was == 1 ]]; then shopt -s nocasematch; else shopt -u nocasematch; fi
    return $hit
}

# _kbc_title_findings <title>: run the title rules over <title> and print one line per finding —
# `L<TAB>id<TAB>length<TAB>limit` for a length rule, `F<TAB>id<TAB>token` for a token — then
# `R<TAB>rewrite`. Rules run in file order. Each token found is cut from the working copy before the
# next match, so it is reported once, and what is left at the end IS the suggested rewrite. rc 2 when
# a pattern matches the empty string: that loop would never end.
_kbc_title_findings() {
    local LC_ALL=C trimmed w id kind bnd icase arg len
    trimmed="$(_kbc_trim_blank "$1")"
    _kbc_norm_ws w "$1"
    while IFS=$'\x1f' read -r id kind bnd icase arg; do
        case "$kind" in
            max_length)
                len="$(jq -rn --arg t "$trimmed" '$t | length')"
                [[ "$len" -le "$arg" ]] || printf 'L\t%s\t%s\t%s\n' "$id" "$len" "$arg" ;;
            prefix)
                if [[ "$w" == "$arg"* ]]; then
                    printf 'F\t%s\t%s\n' "$id" "$arg"
                    _kbc_norm_ws w " ${w:${#arg}}"
                fi ;;
            ere)
                while _kbc_ere_leftmost "$w" "$arg" "$bnd" "$icase"; do
                    if [[ -z "$_KBC_TOK" ]]; then
                        echo "kbcard: $KBC_TEXT_RULES: rule $id pattern '$arg' matches the empty string — the title rules cannot be applied" >&2
                        return 2
                    fi
                    printf 'F\t%s\t%s\n' "$id" "$_KBC_TOK"
                    _kbc_norm_ws w "${w:0:_KBC_TOK_AT} ${w:_KBC_TOK_AT+${#_KBC_TOK}}"
                done ;;
        esac
    done < <(jq -r '.title.rules[] | .id as $id | .checks[]
                    | if .kind == "prefix" then (.values[] as $v | [$id, "prefix", "", "false", $v])
                      else [$id, .kind, (.boundary // ""), ((.ignore_case // false) | tostring), (.ere // (.limit | tostring) // "")] end
                    | join("\u001f")' <<<"$_KBC_RULES")
    printf 'R\t%s\n' "$w"
}

# _kbc_title_bar <verb> <title> [tail]: the plain-language title rules (README.md § Plain-language
# card text). rc 0 when the title passes or the board env opts out (KB_TITLE_BAR=off, for boards that
# mirror external titles); rc 2 with the refusal otherwise. The refusal names each broken rule with
# its tokens and suggests a title without them, plus the tokens as a line for the Technical notes.
_kbc_title_bar() {
    local verb="$1" title="$2" tail="${3:-nothing was sent.}"
    _kbc_bar_state KB_TITLE_BAR "$verb" "the title rules" && return 0
    _kbc_rules || return 2
    local findings
    findings="$(_kbc_title_findings "$title")" || return 2
    [[ "$findings" == R$'\t'* && "$findings" != *$'\n'* ]] && return 0
    local -A summary=() hint=() toks=()
    local order="" id s h kind a b c rewrite="" all="" rlen limit=""
    while IFS=$'\x1f' read -r id s h; do summary[$id]="$s"; hint[$id]="$h"; done \
        < <(jq -r '.title.rules[] | [.id, .summary, (.hint // "")] | join("\u001f")' <<<"$_KBC_RULES")
    local lines=()
    while IFS=$'\t' read -r kind a b c; do
        case "$kind" in
            L) lines+=("  $a (${summary[$a]}): the title is $b characters, over the limit of $c — shorten it"); limit="$c" ;;
            F) [[ " $order " == *" $a "* ]] || order="${order:+$order }$a"
               toks[$a]="${toks[$a]:+${toks[$a]}, }$b"; all="${all:+$all, }$b" ;;
            R) rewrite="$a" ;;
        esac
    done <<<"$findings"
    for id in $order; do
        lines+=("  $id (${summary[$id]}): ${toks[$id]}${hint[$id]:+ — ${hint[$id]}}")
    done
    {
        echo "kbcard: $verb: the title breaks the plain-language card rules (README.md § Plain-language card text) — $tail"
        printf '%s\n' "${lines[@]}"
        if [[ -n "$all" ]]; then
            if [[ -n "$rewrite" ]]; then
                rlen="$(jq -rn --arg t "$rewrite" '$t | length')"
                if [[ -z "$limit" ]]; then
                    limit="$(jq -r '[.title.rules[].checks[] | select(.kind == "max_length") | .limit] | min // empty' <<<"$_KBC_RULES")"
                fi
                echo "  suggested title: $rewrite"
                [[ -z "$limit" || "$rlen" -le "$limit" ]] || echo "    (still $rlen characters, over the limit of $limit — shorten it)"
            else
                echo "  suggested title: nothing is left once those are cut — write the title in plain words"
            fi
            echo "  technical notes line (paste it below the description's Technical notes divider): $all"
        fi
    } >&2
    return 2
}

# --- the twin check: a new title that looks like a live card's (README.md § The twin check) ----

# _kbc_twin_rule: print the loaded rule file's `twin` section (the caller has run _kbc_rules, which
# refuses one with a mistake in it). rc 2 when the file has none: only create-card needs it, so
# the other verbs still work beside a file without it.
_kbc_twin_rule() {
    jq -ce '.twin // empty' <<<"$_KBC_RULES" || {
        echo "kbcard: create-card: $KBC_TEXT_RULES has no twin section, which this kbcard reads to check the title against the board's live cards — install the rule file kbcard shipped with (docs/INSTALL.md §2). Nothing was sent." >&2
        return 2
    }
}

# _kbc_twin_score <title> <rule-json>: read one board's cards (the board search's JSON array) on
# stdin and print a row for each card whose title is a twin of <title> under <rule-json>, the rule
# file's `twin` section: `id<US>stage id<US>title`, most shared words first, then by id. Tabs and
# line breaks in a title become spaces, so a row is one line, and its other control characters
# become `?`. No request, no config read.
_kbc_twin_score() {
    jq -r --arg t "$1" --argjson r "$2" "$KB_JQ_C0_DEFS"'
        def toks: ascii_downcase | [scan($r.token_ere)]
            | map(select(length >= $r.min_token_length)) | unique - $r.stop_words;
        ($t | toks) as $mine
        | [.[] | (.name | toks) as $theirs
           | ([$mine[] | select(IN($theirs[]))] | length) as $shared
           | (($mine + $theirs) | unique | length) as $union
           | select($shared >= $r.min_shared and $shared / $union >= $r.min_share_of_union)
           | {id, stage: .workflow_stage_id, name, shared: $shared}]
        | sort_by(-.shared, .id) | .[]
        | [(.id | tostring), (.stage | tostring), (.name | gsub("[\t\r\n]"; " ") | c0_header)] | join("\u001f")'
}

# _kbc_twin_board_rows <label> <title> <rule-json>: read the whole board of the loaded config and print
# its twins of <title> as `id<US>label<US>column<US>title` rows. Archived cards do not count; a card in
# a finished column does. rc 1 when the board did not return a complete list, rc 2 when the scoring
# fails (a token_ere jq cannot compile, or a card row with no title): either way the check cannot say
# that the title is new, so it refuses.
_kbc_twin_board_rows() {
    local label="$1" title="$2" rule="$3" cards scored id sid name col
    cards="$(_kbc_board_cards "create-card: board $label" ", so the twin check cannot say the title is new. Nothing was sent.")" || return 1
    scored="$(_kbc_twin_score "$title" "$rule" <<<"$cards")" \
        || { echo "kbcard: create-card: the twin check could not score the cards of board $label against the twin section of $KBC_TEXT_RULES (jq failed above). Nothing was sent." >&2; return 2; }
    [[ -n "$scored" ]] || return 0
    while IFS=$'\x1f' read -r id sid name; do
        col="$(stage_name "$sid")" || col="stage $sid"
        printf '%s\x1f%s\x1f%s\x1f%s\n' "$id" "$label" "$col" "$name"
    done <<<"$scored"
}

# _kbc_twin_check <title> <ruled-ids>: the twin check create-card makes before its POST. It scores
# <title> against every live card on this board and on each board KB_TWIN_BOARDS names (comma-separated
# --board names, each loaded through its own board env). rc 0 when no card is a twin, or when
# <ruled-ids> (--not-duplicate-of) names every twin. rc 2 with the candidates listed otherwise, and
# when the rule file has no usable twin section or a listed board has no usable env. rc 1 when a board
# did not return its complete card list.
_kbc_twin_check() {
    local title="$1" given="$2" rule rows more name lrc env="$KB_BOARD_ENV" own_id="$KB_BOARD_ID"
    _kbc_rules || return 2
    rule="$(_kbc_twin_rule)" || return $?
    rows="$(_kbc_twin_board_rows "${board_name:-$KB_BOARD_ID}" "$title" "$rule")" || return $?
    local -a boards=()
    IFS=, read -ra boards <<<"${KB_TWIN_BOARDS:-}"
    for name in "${boards[@]}"; do
        name="$(_kbc_trim_blank "$name")"
        [[ -n "$name" ]] || continue
        lrc=0
        # A subshell, because the other board's env replaces this board's ids, token and stages. A list
        # copied into every board env names this board too, which was read above.
        more="$(_KB_INHERITED_BOARD_ID=""
                kb_load_config "$name" || {
                    echo "kbcard: create-card: KB_TWIN_BOARDS in $env lists '$name', and that board's env could not be loaded (above). Nothing was sent." >&2
                    exit 2
                }
                [[ "$KB_BOARD_ID" != "$own_id" ]] || exit 0
                _kbc_twin_board_rows "$name" "$title" "$rule")" || lrc=$?
        [[ "$lrc" -eq 0 ]] || return "$lrc"
        [[ -z "$more" ]] || rows="${rows:+$rows$'\n'}$more"
    done
    [[ -n "$rows" ]] || return 0
    local id board col t ids="" unruled="" listed=""
    while IFS=$'\x1f' read -r id board col t; do
        ids="${ids:+$ids,}$id"
        listed+="  $id · $board · $col · $t"$'\n'
        [[ ",$given," == *",$id,"* ]] || unruled="${unruled:+$unruled, }$id"
    done <<<"$rows"
    if [[ -z "$unruled" ]]; then
        echo "kbcard: create-card: ruled not a duplicate of $ids (--not-duplicate-of)" >&2
        return 0
    fi
    {
        echo "kbcard: create-card: possible duplicate — $(jq -r '.summary' <<<"$rule"). No card was created:"
        printf '%s' "$listed"
        [[ -z "$given" ]] || echo "  --not-duplicate-of does not name $unruled; it must name every card listed."
        echo "  Decide whether the new card is the same work as one above. If it is, add to that card instead. If it is not, run the same command with --not-duplicate-of $ids (README.md § The twin check)."
    } >&2
    return 2
}

# _kbc_tag_guard <flag> <csv>: rc 2 when a member of a --tags / --add-tags value is a tag the rule file
# keeps out of the tag list: a data tag (the data has a field of its own), or `type:` on a board whose
# env maps a native card type. Members are compared after the blank trim, case-sensitively, by prefix.
# --remove-tags is never refused: it is how a card loses such a tag.
_kbc_tag_guard() {
    local flag="$1" csv="$2" native="" var id rest member m prefix use scope
    [[ -n "$csv" ]] || return 0
    _kbc_rules || return 2
    if [[ "${KB_TYPING_MODE:-}" != tags ]]; then
        for var in "${!KB_TYPE_@}"; do
            id="${!var}"
            if kb_is_uint "$id" && [[ "$id" -gt 0 ]]; then native="$var"; break; fi
        done
    fi
    rest="$csv,"
    while [[ -n "$rest" ]]; do
        member="${rest%%,*}"; rest="${rest#*,}"
        m="$(_kbc_trim_blank "$member")"
        while IFS=$'\x1f' read -r scope prefix use; do
            [[ "$scope" == all || -n "$native" ]] || continue
            [[ "$m" == "$prefix"* ]] || continue
            if [[ "$scope" == all ]]; then
                echo "kbcard: $flag: '$m' is a data tag, and tags are for filtering — use $use instead. Nothing was sent." >&2
            else
                echo "kbcard: $flag: '$m' is refused on this board, whose env maps a native card type ($native) — use $use instead. Nothing was sent." >&2
            fi
            return 2
        done < <(jq -r '.tags | (.refused_prefixes[] | ["all", .prefix, .use_instead]),
                               (.refused_on_native_type_boards[] | ["native", .prefix, .use_instead])
                        | join("\u001f")' <<<"$_KBC_RULES")
    done
    return 0
}
