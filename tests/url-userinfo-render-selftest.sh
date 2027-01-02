#!/usr/bin/env bash
# url-userinfo-render-selftest.sh — no shipped tool may print a URL that can carry credentials
# without masking the userinfo first.
#
# `https://user:password@host/api/v3` is a supported api_base: the host guards judge the host and
# nothing else, and `tests/kb-host-guard-selftest.sh` pins that they accept it. So every message
# that names the base must print the masked form, which a tool makes once, where it RESOLVES the
# base, with `kb_redact_url_userinfo` (`redact_userinfo` in a standalone tool), in a `*_shown` /
# `*_SHOWN` variable. The raw `$api` stays in scope beside it, so a new message can still pick the
# wrong one. This file derives the population from the tree on every run and reports each print of
# a raw base.
#
# ─────────────────────────────── THE PREDICATE ───────────────────────────────
#
# POPULATION — the shell files in `bin/` and `hooks/`, one level, from `_shipped_shell_files` in
# `_shipped-shell-lib.sh`: the set that ci.yml shellchecks. No file list is stored here.
#
# BASE_IDS(file) — the identifiers in that file that hold a WHOLE URL, derived by USE and not by
# NAME, because a search for `$API` misses a base with another name. Read from non-comment lines:
#
#   F1  the identifier is handed to something that TREATS it as a base — one of the two host
#       guards, the standalone `host_ok` mirror, the RFC 3986 authority parser `kb_url_host`,
#       or the paginator `fetch_board_cards`, whose first argument is a base.
#
#   …then the ASSIGNMENT CLOSURE: an identifier whose VALUE BEGINS WITH a member is a member
#   (`local url="$api$qs"`, `KB_API="$api"`, `api="${KB_API:-}"`), iterated to a fixed point.
#
#   ⛔ BEGINS WITH, not merely mentions. `out="$(curl … "$KB_API$path" …)"` MENTIONS the base and
#   holds a RESPONSE BODY. A closure over every mention would make each ordinary message about a
#   response a finding. A URL is BUILT by prefixing a base.
#
#   F2  `host="$(kb_url_host "$api")"` makes `host` a member too. The parser ends the authority at
#       the first '/', '?' or '#', so with a raw one of these in a login the "host" is a piece of
#       the username or password. The host of the MASKED base is safe to print, and is no member.
#
#   ⛔ …AND NOT ACROSS A SANITISER. An assignment whose right-hand side calls
#   `kb_redact_url_userinfo` / `redact_userinfo` does NOT propagate, or `api_shown` would be a
#   member and every correctly masked message a finding.
#
# SANITISED SUBSTITUTIONS ARE REMOVED FIRST. `$(kb_redact_url_userinfo …)` and `$(redact_userinfo …)`
# are dropped from the line before the search, because a base that reaches the output only through
# one of those is already safe. `$(kb_url_host "$api")` is NOT dropped, for the reason in F2.
#
# TWO LINES MAY HOLD `$host`, `_UUR_ACCEPTED_HOST`; a raw base on them is still reported.
#   `KB_OWNER_WHY=…`  Every caller of kb_owner_resolve has passed a host guard, so that host is the
#                     declared one or a subdomain of it, and the operator copies it into the roster.
#   `auth="$KB_URL_USERINFO_MASK@…`  The redactor building its own answer. Its `host` is another
#                     variable of the same name, and this search does not know function scopes.
#
# A FINDING is then a non-comment line that interpolates a BASE_ID in one of two ways:
#
#   POSITION  The base does not stand at the START OF A WORD, whatever command or function gets it. A
#             request begins with its base (`"$api/tasks.json"`); a message carries it after other
#             text (`"no answer from $api"`). The start of a word is a double quote with a blank, `=`,
#             `(` or nothing before it. The rule needs no function name, and it also reads a message
#             on a continuation line and one that is assigned to a variable first.
#
#   WRITER    The line names a writer in `_UUR_WRITERS`, appends to a file (`>>`) or appends to an
#             array (`<name>+=(`, the way board-stats collects its messages), and the base stands
#             anywhere after that. This sees a message that BEGINS with the base. Only the text after
#             the writer counts: the left half of `kb_require_https_host "$api" || bcs_skip "…"` is a
#             call on the base, not a render.
#
# ⚠ WHAT THIS CANNOT SEE:
#   R1  A base printed by a PYTHON helper. `bin/*.py` is not in the population: ci.yml leaves it
#       out because shellcheck cannot parse python.
#   R1b A base that is NEVER guarded and never paginated — handed straight to `curl` and printed.
#       F1 keys on the guard, so there is nothing to key on. A form that reads `curl` arguments
#       would match `"$tmp/$tarball"` and every other path on a curl line.
#   R1c A base at the start of a word that no writer on the SAME line receives: `new_warn "$api gave
#       no answer"` with a function that is not in `_UUR_WRITERS`, or that word on a continuation
#       line. It looks like a request. The list is kept by hand: add a new message function there.
#   R1d A base straight after a closing quote that has a blank before it, as in
#       `new_warn "no answer from "$api`: that quote looks like the start of a word. A writer on the
#       same line still reports it.
#   R2  A base that reaches output through a variable it was assigned to in ANOTHER file. The
#       closure is per-file, because these are separate processes and the lib's callers pass
#       bases in as arguments — which F1 sees at the callee.
#   R3  CURL'S OWN diagnostics. On a URL-PARSE failure (rc 3 — an unescaped `[` or `{` anywhere in
#       the url) curl prints the ENTIRE url, userinfo included. That is third-party output, which
#       no search of our own messages can find.
#   R4  Whether a message is USEFUL. This asserts that the credential is gone; the paired
#       "…and the HOST is still named" legs live with each site, in the selftest that owns
#       that bin's harness (kb-host-guard, kb-board-lib, board-card-start, promote-stage-guard).
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_shipped-shell-lib.sh"
ROOT="$HERE/.."

_mktmp_scratch

# The sanitisers, the things that treat their argument as a base, and the commands and functions
# that print their argument or write it to a file.
_UUR_SANITISERS='kb_redact_url_userinfo|redact_userinfo'
_UUR_BASE_SINKS='kb_url_host|host_ok|kb_require_https_host|kb_require_known_api_host|fetch_board_cards'
_UUR_ACCEPTED_HOST='KB_OWNER_WHY=|auth="[$]KB_URL_USERINFO_MASK@'
_UUR_WRITERS='echo|printf|die|bcs_skip|kb_bcs_log|kb_bcs_note|_bcs_verdict|board_unread|_kbc_board_cards|unusable|spent_refusal|degrade_or_refuse|step_summary|token_role_warn|_kbc_unverified|_kbc_lib_unruled|_kb_owner_warn'

# _uur_base_ids <file> — BASE_IDS(file), one per line, C-collated. See THE PREDICATE above.
_uur_base_ids() {
    awk -v sinks="$_UUR_BASE_SINKS" -v san="$_UUR_SANITISERS" '
    function note(id) { if (id != "" && !(id in base)) { base[id] = 1; grew = 1 } }
    { if ($0 !~ /^[[:space:]]*#/) lines[++n] = $0 }
    END {
        # F1 — handed to something that treats it as a base.
        for (i = 1; i <= n; i++) {
            L = lines[i]
            if (match(L, "(^|[^A-Za-z0-9_])(" sinks ")[[:space:]]+\"?\\$\\{?[A-Za-z_][A-Za-z0-9_]*")) {
                s = substr(L, RSTART, RLENGTH)
                if (match(s, /\$\{?[A-Za-z_][A-Za-z0-9_]*$/)) {
                    id = substr(s, RSTART, RLENGTH); sub(/^\$\{?/, "", id); note(id)
                }
            }
        }
        # Assignment closure, to a fixed point, NOT across a sanitiser. The kb_url_host strip is F2.
        do {
            grew = 0
            for (i = 1; i <= n; i++) {
                L = lines[i]
                if (!match(L, /(^|[[:space:]]|\(|;)(local[[:space:]]+|export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=/)) continue
                lhs = substr(L, RSTART, RLENGTH)
                sub(/=$/, "", lhs); sub(/^.*[[:space:](;]/, "", lhs)
                rhs = substr(L, RSTART + RLENGTH)
                if (rhs ~ "(" san ")") continue          # the sanitiser breaks the chain
                # The VALUE must BEGIN with the member — one optional opening quote, then the
                # interpolation. Anything else (a command substitution, a literal prefix) is a
                # value derived from a base, not a url built on one.
                head = rhs; sub(/^["'\'']/, "", head)
                sub(/^\$\(kb_url_host[[:space:]]+"?/, "", head)
                if (!match(head, /^\$\{?[A-Za-z_][A-Za-z0-9_]*/)) continue
                id = substr(head, RSTART, RLENGTH); sub(/^\$\{?/, "", id)
                if (id in base && id != lhs) note(lhs)
            }
        } while (grew)
        for (k in base) print k
    }' "$1" | LC_ALL=C sort -u
}

# _uur_findings <file> — every raw render, as "<file>:<lineno>: <line>". Empty = clean.
_uur_findings() {
    local f="$1" ids
    ids="$(_uur_base_ids "$f" | paste -sd'|' -)"
    [[ -n "$ids" ]] || return 0
    awk -v ids="$ids" -v san="$_UUR_SANITISERS" -v writers="$_UUR_WRITERS" -v accepted="$_UUR_ACCEPTED_HOST" -v f="$f" '
    BEGIN { base = "\\$\\{?(" ids ")([^A-Za-z0-9_]|$)" }
    # Does <text> hold a base that is not at the start of a word?
    function inside_a_word(text,    before) {
        before = ""
        while (match(text, base)) {
            before = before substr(text, 1, RSTART - 1)
            if (before !~ /(^|[[:space:]=(])"$/) return 1
            before = before "$"; text = substr(text, RSTART + 1)
        }
        return 0
    }
    function report() { printf "%s:%d: %s\n", f, NR, $0 }
    {
        if ($0 ~ /^[[:space:]]*#/) next
        L = $0
        if (L ~ accepted) gsub(/[$]host/, "", L)
        # Drop every sanitised substitution before looking for a raw id.
        while (match(L, "\\$\\((" san ")[^)]*\\)")) L = substr(L, 1, RSTART - 1) substr(L, RSTART + RLENGTH)
        if (inside_a_word(L)) { report(); next }
        # Narrow to what the output statement is actually GIVEN — the text from the FIRST output
        # writer (or append) to end of line. A writer name occurring later inside the
        # message text cannot move the cut, because the first one wins.
        if (!match(L, "(^|[^A-Za-z0-9_])(" writers ")([^A-Za-z0-9_]|$)")) {
            if (!match(L, />>|[A-Za-z0-9_]\+=\(/)) next
        }
        L = substr(L, RSTART)
        if (L ~ base) report()
    }' "$f"
}

# _uur_sweep <root> — the findings over the whole shipped population, one per line.
_uur_sweep() {
    local root="$1" rel
    while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        _uur_findings "$root/$rel" | sed "s|^$root/||"
    done < <(_shipped_shell_files "$root")
}

echo "== the derivation carries real data, and its population is CI's own (positive controls) =="
# An assertion of ABSENCE over an empty population is satisfied by everything and measures
# nothing. Three legs, before the gate itself: the file population is CI's, it is non-empty,
# and the id derivation found the bases that are certainly there.
eq "the shipped population matches what ci.yml shellchecks" "" "$(_ci_shellcheck_drift "$ROOT")"
_POP="$(_shipped_shell_files "$ROOT" | wc -l | tr -d ' ')"
eq "the shipped population is non-empty" "false" "$([[ "$_POP" -eq 0 ]] && echo true || echo false)"
_LIB_IDS="$(_uur_base_ids "$ROOT/bin/_kb-board-lib.sh")"
eq "the lib's own api base is derived as a base" "true" "$(has_line 'KB_API' "$_LIB_IDS")"
eq "…and so is the guards' parameter"            "true" "$(has_line 'api'    "$_LIB_IDS")"
eq "…and the url the paginator builds from it"   "true" "$(has_line 'url'    "$_LIB_IDS")"
eq "⛔ …but NOT the redacted spelling (the sanitiser breaks the chain)" "false" \
   "$(has_line 'api_shown' "$_LIB_IDS")"
eq "…nor the url built from the redacted spelling"                     "false" \
   "$(has_line 'url_shown' "$_LIB_IDS")"
_PRC_IDS="$(_uur_base_ids "$ROOT/bin/promote-released-cards")"
eq "the standalone mover's base is derived too"  "true"  "$(has_line 'API'       "$_PRC_IDS")"
eq "⛔ …and its redacted spelling is not"         "false" "$(has_line 'API_SHOWN' "$_PRC_IDS")"

echo "== the gate DISCRIMINATES — a planted raw render is reported (the control that can fail) =="
# Each mutant is a real shipped file with ONE line added or reverted, swept in place, so the
# control takes the same code path as the gate.
_plant() {  # <label> <src-rel> <sed-program> <expect-found: true|false>
    local label="$1" src="$2" prog="$3" want="$4" d
    d="$TMP/plant"; rm -rf "$d"; mkdir -p "$d/bin" "$d/hooks"
    # `find -exec cp`, not a glob: a glob plus `|| true` swallows a partial copy, and a mutant
    # swept over a SHORTER population than the real one is the exact failure this file exists to
    # catch elsewhere. The count is asserted below, so a partial copy reds instead of passing.
    find "$ROOT/bin" "$ROOT/hooks" -maxdepth 1 -type f \
        -exec sh -c 'cp "$1" "$2/$(basename "$(dirname "$1")")/"' _ {} "$d" \;
    eq "$label — the mutant tree is a COMPLETE copy of the population" \
       "$(_shipped_shell_files "$ROOT" | wc -l | tr -d ' ')" \
       "$(_shipped_shell_files "$d"    | wc -l | tr -d ' ')"
    sed -i "$prog" "$d/$src"
    local out; out="$(_uur_sweep "$d")"
    eq "$label" "$want" "$([[ -n "$out" ]] && echo true || echo false)"
    _PLANT_OUT="$out"
}

# M1 — a brand-new message on a brand-new error path, exactly the shape this gate exists for.
_plant "M1: a NEW message echoing the raw base is REPORTED" bin/_kb-board-lib.sh \
    '/^kb_redact_url_userinfo() {/i echo "kb: something went wrong talking to $api" >&2' true
eq "M1: …and the report names the file and the line" "true" \
   "$(has 'bin/_kb-board-lib.sh:' "$_PLANT_OUT")"

# M2 — the durable log line printing the unmasked url.
_plant "M2: reverting the durable FAILED-FETCH log to \$url is REPORTED" bin/_kb-board-lib.sh \
    's/GET \$url_shown FAILED-FETCH/GET $url FAILED-FETCH/' true

# M3 — the standalone mover's refuse-to-send die, reverted to the raw base.
_plant "M3: reverting the promote refusal to \$API is REPORTED" bin/promote-released-cards \
    "s/api_base '\\\$API_SHOWN'/api_base '\\\$API'/" true

# M4 — board-card-start's DURABLE bcs_skip, reverted.
_plant "M4: reverting board-card-start's durable skip to \$api is REPORTED" bin/board-card-start \
    "s/api_base '\\\$api_shown' failed/api_base '\\\$api' failed/" true

# M5 — THE NEGATIVE CONTROL, and the one that decides whether the gate says anything. An
# untouched tree must be CLEAN; a gate that reported every line would satisfy M1–M4 while being
# useless. `p;d` is a sed no-op, so the copy is byte-identical to the tree.
_plant "M5: NEGATIVE CONTROL — the untouched tree is clean" bin/_kb-board-lib.sh 'p;d' false

# _findings_after <src-rel> <text> — the findings in <text>, added at the end of a copy of a shipped file
# that holds a base. Each is "<line of <text>>: <that line>".
_findings_after() {
    local n; n="$(wc -l < "$ROOT/$1" | tr -d ' ')"
    cp "$ROOT/$1" "$TMP/planted"
    printf '%s\n' "$2" >> "$TMP/planted"
    _uur_findings "$TMP/planted" | awk -v n="$n" -v path="$TMP/planted:" '
        { s = substr($0, length(path) + 1); i = index(s, ":"); at = substr(s, 1, i - 1) - n
          if (at > 0) print at substr(s, i) }'
}

# M6 — THE WRITER RULE: a row for each name in the list and for the two kinds of append. The base
# stands at the start of its word, where the position rule does not see it.
_CALLS=""
while read -r src call; do
    _CALLS+="$call"$'\n'
    eq "M6: a raw base at the start of a message, \`$call\` ($src), is REPORTED" \
       "1: $call" "$(_findings_after "$src" "$call")"
done <<'WRITERS'
bin/_kb-board-lib.sh echo "$api gave no answer" >&2
bin/_kb-board-lib.sh printf '%s\n' "$api gave no answer" >&2
bin/_kb-board-lib.sh cat >> "$log" <<< "$api gave no answer"
bin/_kb-board-lib.sh _kb_owner_warn "$api gave no answer"
bin/board-card-start bcs_skip "$api gave no answer"
bin/board-card-start kb_bcs_log "$api gave no answer"
bin/board-card-start kb_bcs_note "$api gave no answer"
bin/board-card-start _bcs_verdict not_checked "" "$api gave no answer"
bin/board-snapshot board_unread "$label" "$API gave no answer"
bin/board-stats fails+=("$API gave no answer")
bin/kbcard cards="$(_kbc_board_cards "$KB_API" "")" || exit 1
bin/kbcard _kbc_unverified patch "on task 1" "$KB_API gave no answer"
bin/kbcard _kbc_lib_unruled "$KB_API" "the move" kb_card_pinned 127
bin/next-dl unusable "$api gave no answer"
bin/next-dl spent_refusal "$api gave no answer"
bin/next-dl degrade_or_refuse "$api gave no answer"
bin/promote-released-cards die "$API gave no answer"
bin/promote-released-cards step_summary "$API gave no answer"
bin/promote-released-cards token_role_warn "$API gave no answer"
WRITERS
_NO_ROW=""
for _w in ${_UUR_WRITERS//|/ }; do [[ "$_CALLS" == *"$_w "* ]] || _NO_ROW+="$_w "; done
eq "M6: every name in the list has a row" "" "$_NO_ROW"

# M7 — THE POSITION RULE, with the list of writers switched off, so that only this rule can report.
_by_position() { (_UUR_WRITERS='no_such_writer'; _findings_after "$@"); }
while read -r src call; do
    eq "M7: a raw base inside a message, \`$call\` ($src), is REPORTED without the list" \
       "1: $call" "$(_by_position "$src" "$call")"
done <<'MESSAGES'
bin/promote-released-cards token_role_warn "no answer from $API"
bin/kbcard _kbc_unverified patch "on task 1" "no answer from $KB_API"
bin/kbcard _kbc_lib_unruled "patch at $KB_API" "the move" kb_card_pinned 127
bin/_kb-board-lib.sh _kb_owner_warn "no answer from $KB_API"
bin/board-card-start a_new_warning "api_base '${api}' failed"
bin/board-card-start a_new_warning "$api" "no answer from $api"
bin/board-card-start msg="no answer from $api"
MESSAGES
eq "M7: …and so is a message on a continuation line" '2:     "no answer from $api"' \
   "$(_by_position bin/board-card-start $'a_new_warning \\\n    "no answer from $api"')"
# The control: a rule that reported every base would pass all the rows above.
while read -r call; do
    eq "M7: CONTROL — a request that begins with the base, \`$call\`, is allowed" "" \
       "$(_findings_after bin/board-card-start "$call")"
done <<'REQUESTS'
a_new_request GET "$api/tasks/1.json"
body="$(curl -sS "${api}/tasks/1.json")"
url="$api/tasks/1.json"
REQUESTS
eq "M7: CONTROL — …and on a continuation line" "" \
   "$(_findings_after bin/board-card-start $'a_new_request GET \\\n    "$api/tasks/1.json"')"

# M8 — THE PARSED HOST of a raw base is as unsafe as the base; the host of the masked one is not.
while read -r src call; do
    eq "M8: a raw base or its host, \`$call\` ($src), is REPORTED" \
       "1: $call" "$(_findings_after "$src" "$call")"
done <<'HOSTS'
bin/_kb-board-lib.sh echo "api base host '$host' is refused" >&2
bin/board-snapshot echo "api host '$(kb_url_host "$API")' is refused"
bin/_kb-board-lib.sh KB_OWNER_WHY="no entry for '$host' at $KB_API"
HOSTS
while read -r src call; do
    eq "M8: CONTROL — \`$call\` ($src) is allowed" "" "$(_findings_after "$src" "$call")"
done <<'HOSTS'
bin/_kb-board-lib.sh echo "api base host '$host_shown' is refused" >&2
bin/board-snapshot echo "api host '$(kb_url_host "$(kb_redact_url_userinfo "$API")")' is refused"
bin/_kb-board-lib.sh KB_OWNER_WHY="no entry for this board instance ('$host')"
HOSTS

echo "== THE GATE — no shipped tool renders a URL that can carry userinfo =="
_FOUND="$(_uur_sweep "$ROOT")"
if [[ -n "$_FOUND" ]]; then
    bad "a raw URL render reached an output stream — route it through kb_redact_url_userinfo (or redact_userinfo in a standalone) at the point the base is RESOLVED, not at the message:"
    printf '       %s\n' "$_FOUND" >&2
else
    ok "no line in bin/ + hooks/ ($_POP files) holds a raw base inside a word or after a writer this gate knows"
fi

_summary "url-userinfo-render-selftest"
