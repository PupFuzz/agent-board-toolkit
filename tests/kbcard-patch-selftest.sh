#!/usr/bin/env bash
# kbcard-patch-selftest.sh — the fields `kbcard patch` and `create-card` write: the assignee, the
# payload text fields and their `--clear`, and the tag list. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
_mktmp_scratch

_part_new "--assign and --unassign"; ( _part_begin --home
# ---------------------------------------------------------------------------
echo "== patch --assign / --unassign — the collision detector, and the finished-column rules (card#9169, card#10868) =="
# THE GAP (roundtable #443): a card whose STAGE never moved is indistinguishable from an
# unclaimed one, so two seats pull the same work and neither finds out. The board has a native
# field that answers it — assigned_user_id — and nothing in the fleet wrote it. Writing it is
# only half an answer, though: a writer that silently overwrote whatever was there would leave
# the same board state either way. THE REFUSAL is the detector, so it is what this block is
# mostly about.
#
# WHY THIS BLOCK DRIVES THE BIN AS A PROCESS. Two of the properties are properties of code a
# stubbed `kb_api` shell function REPLACES: that a refusal issues NO PATCH (asserted off the
# request log, not off a body file a stub happened not to write), and that a 401/403 on an
# assignment write is named as an install fault — which reads KB_HTTP, a global the real kb_api
# sets and a stub never does. So the seam sits below the lib, as the comment/delete blocks' do.
_fresh_home
# The seat→id map is THIS BOARD'S OWN ENV, the KB_STAGE_*/KB_TYPE_* shape — which is what lets
# a seat with no other product installed resolve a name at all. Declared here as a board env
# line for that reason: if it were read from anywhere else, this call would not need it.
kb_stub_board_config dev 42 \
    'export KB_USER_KANBAN_SOLO=7' \
    'export KB_USER_SOLA_PM=9' \
    'export KB_STAGE_IN_REVIEW=50' \
    'export KB_STAGE_SHIPPED_TO_DEV=51' \
    'export KB_STAGE_WONT_DO=60' \
    'export KB_STAGE_DONE=70'
kb_stub_install

# The route table. KB_STUB_HOLDER is what the card's assignment READ answers (`null`, or an id);
# KB_STUB_READ swaps that read for the two ways it can fail to be a MEASUREMENT; the PATCH echo
# is the request MERGED onto the card, which is what a post-write TaskResource is, so the stage
# compare in _kbc_confirm_stage sees the stage the call asked for.
kb_stub_route() {
    local method="$1" url="$2" body="$3" http
    case "$method $url" in
        "GET "*/tasks/505.json*)
            case "${KB_STUB_READ:-ok}" in
                403)    printf '403\n{"message":"This action is unauthorized."}' ;;
                nojson) printf '200\n<html>502 Bad Gateway</html>' ;;
                nocard) printf '200\n{"ok":true}' ;;
                *)      printf '200\n{"data":{"id":505,"name":"probe","workflow_stage_id":%s,"assigned_user_id":%s}}' "${KB_STUB_STAGE:-48}" "${KB_STUB_HOLDER:-null}" ;;
            esac ;;
        "PATCH "*/tasks/505.json)
            http="${KB_STUB_PATCH_HTTP:-200}"
            printf '%s\n' "$http"
            case "$http" in
                2*) jq -cn --argjson b "$body" \
                        '{data: ({id:505,name:"probe",workflow_stage_id:48,assigned_user_id:null} + $b)}' ;;
                *)  printf '{"message":"This action is unauthorized."}' ;;
            esac ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
unset KB_STUB_HOLDER KB_STUB_READ KB_STUB_PATCH_HTTP

# pbody — the assignment field of the PATCH this run issued, as [has,value]. `has` matters as
# much as the value: an OMITTED key and an explicit `null` are different writes (the API merges
# per-key), and a test reading only the value cannot tell "cleared" from "left alone".
pbody() { kb_stub_bodies PATCH /tasks/505.json | jq -c '[has("assigned_user_id"), .assigned_user_id]'; }

# --- the offline preflight: a config gap costs NO request ------------------------------
kbc patch --task 505 --assign no-such-seat
eq "unknown seat → rc 2"                          "2" "$rc"
eq "unknown seat → NOT ONE request was issued"    "0" "$(kb_stub_total)"
eq "unknown seat names the var to declare"        "true" "$(has 'KB_USER_NO_SUCH_SEAT' "$err")"
eq "…and enumerates what this board DOES define"  "true" "$(has 'KB_USER_KANBAN_SOLO=7' "$err")"

kbc patch --task 505 --assign kanban-solo --unassign
eq "--assign + --unassign → rc 2"                 "2" "$rc"
eq "…and no request"                              "0" "$(kb_stub_total)"
eq "…names them as mutually exclusive"            "true" "$(has 'mutually exclusive' "$err")"

kbc patch --task 505 --steal
eq "--steal with neither direction → rc 2"        "2" "$rc"
eq "…and no request"                              "0" "$(kb_stub_total)"
eq "…says what --steal is FOR"                    "true" "$(has "overwrite ANOTHER seat's claim" "$err")"

kbc patch --task 505 --assign 0
eq "--assign 0 → rc 2 in its own words"           "2" "$rc"
eq "…and does not blame a board-env line"         "true" "$(has 'ids are positive integers' "$err")"

# --- the happy path: an UNHELD card ----------------------------------------------------
KB_STUB_HOLDER=null kbc patch --task 505 --assign kanban-solo
eq "assigning an unheld card → rc 0"              "0" "$rc"
eq "…writes the SEAT'S id, resolved from the board env" '[true,7]' "$(pbody)"
eq "…and READ the card before writing it"         "1" "$(kb_stub_count GET /tasks/505.json)"
eq "…the echo carries what the server recorded"   "7" "$(jq -c '.assigned_user_id' <<<"$out")"
# A numeric id needs no map at all — the map is for NAMES, and a board that declares none can
# still assign.
KB_STUB_HOLDER=null kbc patch --task 505 --assign 12345
eq "a numeric --assign passes through unmapped"   '[true,12345]' "$(pbody)"

# --- ⭐ THE REFUSAL, which is the collision detector -----------------------------------
KB_STUB_HOLDER=9 kbc patch --task 505 --assign kanban-solo
eq "assigning over ANOTHER seat's claim → rc 1"   "1" "$rc"
eq "⭐ …and issues NO PATCH AT ALL"                "0" "$(kb_stub_count PATCH /tasks/505.json)"
eq "…names the seat that HOLDS it"                "true" "$(has 'already held by sola_pm (user 9)' "$err")"
eq "…names the seat it would have gone to"        "true" "$(has 'kanban_solo (user 7)' "$err")"
eq "…says outright that nothing was written"      "true" "$(has 'NOTHING WAS WRITTEN' "$err")"
eq "…and names the way out"                       "true" "$(has '--steal' "$err")"
# The holder's id is the answer even where no name exists for it — a refusal that could not
# render a name must still say WHOSE it is, or it has not detected anything.
KB_STUB_HOLDER=555 kbc patch --task 505 --assign kanban-solo
eq "an UNMAPPED holder is still named, by raw id" "true" "$(has 'already held by user 555' "$err")"
eq "…and no name is invented for it"              "false" "$(has 'user 555)' "$err")"
eq "…still no PATCH"                              "0" "$(kb_stub_count PATCH /tasks/505.json)"

# --steal: the same call, opted in — and it must SAY whose claim it took.
KB_STUB_HOLDER=9 kbc patch --task 505 --assign kanban-solo --steal
eq "--steal over a held card → rc 0"              "0" "$rc"
eq "…and the write happens"                       '[true,7]' "$(pbody)"
eq "…naming who it was taken FROM"                "true" "$(has 'TAKING the card from sola_pm (user 9)' "$err")"
eq "…and who it went to"                          "true" "$(has 'assigning it to kanban_solo (user 7)' "$err")"
eq "…and that the previous holder is not told"    "true" "$(has 'NOT notified' "$err")"

# Assigning the seat that ALREADY holds it is not a collision: same id in, same id out, and no
# refusal — otherwise a re-run of an interrupted take would need --steal to finish itself.
KB_STUB_HOLDER=7 kbc patch --task 505 --assign kanban-solo
eq "re-assigning the CURRENT holder → rc 0"       "0" "$rc"
eq "…writes the same id"                          '[true,7]' "$(pbody)"
eq "…and refuses nothing"                         "false" "$(has 'REFUSING' "$err")"

# --- --unassign: not gated, but never silent ------------------------------------------
KB_STUB_HOLDER=9 kbc patch --task 505 --unassign
eq "--unassign over ANOTHER seat's claim → rc 0"  "0" "$rc"
eq "…writes an explicit null (the API's clear)"   '[true,null]' "$(pbody)"
eq "…and NAMES the holder it released"            "true" "$(has "RELEASING sola_pm (user 9)'s assignment" "$err")"
KB_STUB_HOLDER=null kbc patch --task 505 --unassign
eq "--unassign on an unheld card is a quiet no-op" "false" "$(has 'RELEASING' "$err")"
eq "…and still writes the clear"                  '[true,null]' "$(pbody)"

# --- the read is a MEASUREMENT or it is a refusal --------------------------------------
# A 403 on the read and a 2xx no card can be read out of are the two ways "who holds this card"
# can come back unanswered. Both look exactly like "nobody holds it" to a filter that projects
# the field alone — which is why the guard tests the CARD's readability first.
KB_STUB_READ=403 kbc patch --task 505 --assign kanban-solo
eq "an UNREADABLE assignment (403) → rc 1"        "1" "$rc"
eq "…and NO PATCH is issued"                      "0" "$(kb_stub_count PATCH /tasks/505.json)"
eq "…saying the check could not be made"          "true" "$(has 'could NOT be read' "$err")"
KB_STUB_READ=nocard kbc patch --task 505 --assign kanban-solo
eq "a 2xx carrying no card → rc 1"                "1" "$rc"
eq "…and NO PATCH is issued"                      "0" "$(kb_stub_count PATCH /tasks/505.json)"
eq "…and says nothing was read"                   "true" "$(has 'no card could be read out of its body' "$err")"
# --steal is the opt-out of the CHECK, so it proceeds — and says what it could not see.
KB_STUB_READ=403 kbc patch --task 505 --assign kanban-solo --steal
eq "--steal past an unreadable card → rc 0"       "0" "$rc"
eq "…the write happens"                           '[true,7]' "$(pbody)"
eq "…and it says the holder went unread"          "true" "$(has 'never saw' "$err")"

# --- ⚠ the write the board's TOKEN may not be allowed to make --------------------------
# assigned_user_id is a write this toolkit did not previously make, so a role that never
# needed `task.update` is only found out about HERE. A bare `HTTP 403` reads as a card problem
# and gets retried forever; this names it as the install fault it is.
KB_STUB_HOLDER=null KB_STUB_PATCH_HTTP=403 kbc patch --task 505 --assign kanban-solo
eq "a 403 on the assignment write is non-zero"    "1" "$rc"
eq "⚠ …and is named as an INSTALL FAULT"           "true" "$(has 'INSTALL FAULT' "$err")"
eq "…naming the permission it needs"              "true" "$(has 'task.update' "$err")"
eq "…and that retrying cannot help"               "true" "$(has 'every time' "$err")"
# THE NEGATIVE CONTROL that makes the line attributable: the same 403 on a patch carrying NO
# assignment says nothing of the sort — the diagnostic is about this write, not about 403s.
KB_STUB_PATCH_HTTP=403 kbc patch --task 505 --dl DL-7
eq "the same 403 on a non-assigning patch is still non-zero" "1" "$rc"
eq "…and does NOT claim an assignment install fault"         "false" "$(has 'INSTALL FAULT' "$err")"

# --- ⭐ a FINISHED move KEEPS the assignment (card#10868 Q2) -------------------------------
# The assignee of a finished card is the record of who did the work, so neither `move` nor
# `patch --column` touches the field on the way into a finished column: the key is ABSENT from the
# write, not nulled. `has` is the load-bearing half — an omitted key and an explicit null are
# different writes.
for _fc in shipped_to_dev wont_do; do
    kbc move --task 505 --column "$_fc"
    eq "move → $_fc leaves the assignment ALONE (key absent)" '[false,null]' "$(pbody)"
    eq "…and says nothing about an assignment"                "false" "$(has 'assignment' "$err")"
done
kbc patch --task 505 --column shipped_to_dev
eq "patch --column shipped_to_dev leaves it alone too"   '[false,null]' "$(pbody)"
KB_STUB_HOLDER=null kbc patch --task 505 --column shipped_to_dev --assign sola-pm
eq "an explicit --assign beside a finished column is written as asked" '[true,9]' "$(pbody)"
eq "…with no terminal-column notice at all"              "false" "$(has 'terminal column' "$err")"

# --- ⭐ a FINISHED card's assignee is the record of who did the work: --assign over it is REFUSED ---
# The collision detector answers on EVERY column exactly as it did before card#10868: an assignee
# on a card that is already finished (Shipped, Won't Do, Done) is still another user's, and taking
# it needs --steal. No operator ruling authorizes overwriting the record of who did the work.
for _fs in 51 60 70; do
    KB_STUB_STAGE=$_fs KB_STUB_HOLDER=9 kbc patch --task 505 --assign kanban-solo
    eq "⭐ --assign over another user's assignee on a FINISHED card (stage $_fs) → rc 1, NO PATCH" "1|0|true" \
       "$rc|$(kb_stub_count PATCH /tasks/505.json)|$(has 'REFUSING to assign' "$err")"
done
KB_STUB_STAGE=51 KB_STUB_HOLDER=9 kbc patch --task 505 --assign kanban-solo --steal
eq "…and --steal still takes it, loudly"                 "0|[true,7]|true" "$rc|$(pbody)|$(has 'TAKING the card from sola_pm (user 9)' "$err")"

unset -f pbody kb_stub_route
unset KB_STUB_HOLDER KB_STUB_READ KB_STUB_PATCH_HTTP KB_STUB_STAGE _fc _fs
_part_end ) &>"$PART_LOG" &

# ---------------------------------------------------------------------------
echo "== payload free-text flags — a visually blank value is refused, not sent (card#9338) =="
# The board trims a whitespace-only value to null, which CLEARS the stored field at rc 0. A blank
# pr_url or issue_url also detaches the card from its repo, so a release promote skips it.
#
# THE POPULATION IS DERIVED, NOT TYPED. `_payload_flags` reads each verb's own
# `_kbc_build_payload` call and resolves every variable it passes back to the case arm that sets
# it. The two lists below are the CLASSIFICATION of that set — free text, or a correlation ref
# with a dedicated validator — and the parity leg reds in both directions, so a payload flag
# added to either verb cannot land without being classified (and so driven) here.
# ⚠ What it cannot see: a payload key written by some route other than `_kbc_build_payload`.
PAYLOAD_TEXT_FLAGS=(--issue-url --origin --pr-url --version)
PAYLOAD_REF_FLAGS=(--dl --issue --pr)   # each has its own validator, driven in kbcard-selftest.sh
PAYLOAD_CLEAR_FLAGS=(--clear)           # patch ONLY — the clearer, driven in its own block below

# _payload_flags <bin> <function> — the flags whose values <function> hands to _kbc_build_payload.
_payload_flags() {
    awk -v fn="$2" '
    $0 ~ "^" fn "[(][)] [{]" { inside = 1; next }
    inside && /^}/ { inside = 0 }
    !inside || /^[[:space:]]*#/ { next }
    /^[[:space:]]+--[a-z-]+[)] kb_require_value / && match($0, /[a-z_]+="[$]2"/) {
        f = $0; sub(/^[[:space:]]+/, "", f); sub(/[)].*$/, "", f)
        v = substr($0, RSTART, RLENGTH); sub(/=.*$/, "", v)
        flag[v] = f
    }
    /_kbc_build_payload "/ { call = $0 }
    END {
        s = call
        while (match(s, /"[$][a-z_]+"/)) {
            v = substr(s, RSTART + 2, RLENGTH - 3); s = substr(s, RSTART + RLENGTH)
            print ((v in flag) ? flag[v] : "UNRESOLVED:" v)
        }
    }' "$1" | LC_ALL=C sort
}
_pf_classified="$(printf '%s\n' "${PAYLOAD_TEXT_FLAGS[@]}" "${PAYLOAD_REF_FLAGS[@]}" | LC_ALL=C sort | tr '\n' ' ')"
for _verb in create-card patch; do
    _pf_derived="$(_payload_flags "$BIN" "cmd_${_verb//-/_}" | tr '\n' ' ')"
    _pf_expect="$_pf_classified"
    [[ "$_verb" == patch ]] && _pf_expect="$(printf '%s\n' "${PAYLOAD_TEXT_FLAGS[@]}" "${PAYLOAD_REF_FLAGS[@]}" \
        "${PAYLOAD_CLEAR_FLAGS[@]}" | LC_ALL=C sort | tr '\n' ' ')"
    # Positive control FIRST: an empty derivation would make every loop below drive nothing.
    eq "$_verb: the payload-flag derivation carries real data (positive control)" "false" \
       "$([[ -z "$_pf_derived" ]] && echo true || echo false)"
    eq "$_verb: every payload flag is classified, and nothing classified is gone" \
       "$_pf_expect" "$_pf_derived"
done

# _pf_home — the scratch HOME of a payload part, with its boards.
_pf_home() {
    _fresh_home
    kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_CF_VERSION_TARGET=77'
    kb_stub_board_config nover 43 'export KB_STAGE_BACKLOG=48'
    kb_stub_install
}
PF_CARD='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
export PF_CARD
kb_stub_route() {
    case "$1 $2" in
        "POST "*/tasks.json)        printf '201\n%s' "$PF_CARD" ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "PATCH "*/tasks/*.json)     printf '200\n%s' "$PF_CARD" ;;
        "GET "*/tasks/*.json)       printf '200\n%s' "${PF_READ_CARD:-$PF_CARD}" ;;
    esac
}
export -f kb_stub_route

# pf <verb> <args…> — drive a verb with only what it REQUIRES plus the flags under test.
pf() {
    local verb="$1"; shift
    case "$verb" in
        create-card) PF_METHOD=POST;  PF_PATH='/tasks.json';     kbc create-card --type fr --name probe "$@" ;;
        patch)       PF_METHOD=PATCH; PF_PATH='/tasks/505.json'; kbc patch --task 505 "$@" ;;
    esac
}
# pf_values — every value the last write put in task.payload, as a JSON array. Keyless on
# purpose: the property is the value that reached the payload, whichever key the flag writes
# (--version writes `version_target`).
pf_values() { kb_stub_bodies "$PF_METHOD" "$PF_PATH" | jq -c '[(.payload // {})[]]'; }

PF_NBSP=$'\xc2\xa0'
PF_BLANKS=('   ' $'\t' $'\r\n' $' \t\r\n ' $'\v' $'\f' $' \v\f ')
for _verb in create-card patch; do
  _part_new "blank payload text, $_verb"; ( _part_begin --home
  _pf_home
  for _flag in "${PAYLOAD_TEXT_FLAGS[@]}"; do
    _L="$_verb $_flag"
    for _b in "${PF_BLANKS[@]}"; do
        _bn="$(jq -cn --arg s "$_b" '$s')"
        pf "$_verb" "$_flag" "$_b"
        eq "$_L $_bn → rc 2"                              "2" "$rc"
        eq "$_L $_bn → refused as holding no text, by flag" "true" "$(has "$_flag holds no" "$err")"
        eq "$_L $_bn → issues NO request"                  "0" "$(kb_stub_total)"
    done
    # The positive controls that make the zeros above a measurement: the same door accepts any
    # value with text, and the refusal rewrites none of it — padding is not trimmed by it.
    pf "$_verb" "$_flag" $'  padded\ttext  '
    eq "$_L padded text → rc 0"                          "0" "$rc"
    eq "$_L padded text → padding survives to the wire"  "$(jq -cn --arg s $'  padded\ttext  ' '[$s]')" "$(pf_values)"
    # The documented residue: blank is six ASCII characters, so U+00A0 is content and is sent.
    pf "$_verb" "$_flag" "$PF_NBSP"
    eq "$_L U+00A0-only → rc 0, a non-ASCII blank is CONTENT" "0" "$rc"
    eq "$_L U+00A0-only → sent verbatim"                 "$(jq -cn --arg s "$PF_NBSP" '[$s]')" "$(pf_values)"
    # THE CR LEGS: the check passes `verbatim`, so it must not fold CRLF or trim a trailing
    # newline — and without these legs a refusal that did both passed the whole suite while
    # changing the bytes sent. The expectation is the value exactly as passed. (Until card#9423 it
    # was "a\r" / "x\r": the assembler's k=v line-split ended the value at the first LF. That
    # serialization is retired, and these pins moved with it deliberately.)
    pf "$_verb" "$_flag" $'a\r\nb'
    eq "$_L interior CRLF → rc 0"                        "0" "$rc"
    eq "$_L interior CRLF → not folded by the check (\"a\\r\\nb\" reaches the wire)" \
       '["a\r\nb"]' "$(pf_values)"
    pf "$_verb" "$_flag" $'x\r\n'
    eq "$_L trailing CRLF → rc 0"                        "0" "$rc"
    eq "$_L trailing CRLF → not trimmed by the check (\"x\\r\\n\" reaches the wire)" \
       '["x\r\n"]' "$(pf_values)"
  done
  # The correlation refs already refuse through their own validators; held here so "no payload
  # flag accepts a visually blank value" is a claim about the derived set, not about four of it.
  for _flag in "${PAYLOAD_REF_FLAGS[@]}"; do
    pf "$_verb" "$_flag" '   '
    eq "$_verb $_flag whitespace-only → rc 2"            "2" "$rc"
    eq "$_verb $_flag whitespace-only → issues NO request" "0" "$(kb_stub_total)"
  done
  _part_end ) &>"$PART_LOG" &
done

_part_new "--version on a board with no version field"; ( _part_begin --home
_pf_home
# A blank --version is a MALFORMED INVOCATION whether or not this board would have used it: the
# refusal sits ahead of the KB_CF_VERSION_TARGET branch. The control proves that branch is live
# on this board (a real value is ignored with its warning), so the rc 2 is the blank check's.
kbc --board nover patch --task 505 --version '   '
eq "--version blank on a board with no version field → rc 2" "2" "$rc"
eq "…refused as holding no text"                     "true" "$(has '--version holds no' "$err")"
eq "…and issues NO request"                          "0" "$(kb_stub_total)"
kbc --board nover patch --task 505 --version v1.2.3 --dl DL-7
eq "control: a real --version there is ignored, not refused" "true" "$(has '--version ignored' "$err")"
eq "…and the call still lands"                       "0" "$rc"
_part_end ) &>"$PART_LOG" &

echo "== payload keys are serialized per key, typed by contract (card#9423) =="
# The four text flags go out as JSON strings, exactly as passed; only pr_number and issue_number
# are sent as numbers. So "1.10", "nan", " 123 " and "1e3" keep their text, a newline neither
# truncates nor clears a value, and a line shaped `key=value` writes no key of its own.
#
# The population is PAYLOAD_TEXT_FLAGS, derived above from each verb's own call. Every leg
# asserts the WHOLE payload object, so an extra key (the injection) reds as surely as a re-typed
# or truncated value.
_pk_key() {
    case "$1" in
        --origin) echo origin ;; --version) echo version_target ;;
        --pr-url) echo pr_url ;; --issue-url) echo issue_url ;;
        *) echo "UNMAPPED:$1" ;;
    esac
}
pf_payload() { kb_stub_bodies "$PF_METHOD" "$PF_PATH" | jq -c '.payload'; }
PK_VALUES=('1.10' ' 123 ' '00123' '1e3' 'nan' 'inf' 'null' 'true' $'\nfoo' $'foo\nversion_target=evil'
           $'foo\npr_url=https://github.com/evil/r/pull/1' $'a\r\nb' $'x\r\n' $'  padded\ttext  '
           'https://github.com/o/r/pull/7')
for _verb in create-card patch; do
  _part_new "payload serialization, $_verb"; ( _part_begin --home
  _pf_home
  for _flag in "${PAYLOAD_TEXT_FLAGS[@]}"; do
    for _v in "${PK_VALUES[@]}"; do
        _vn="$(jq -cn --arg s "$_v" '$s')"
        pf "$_verb" "$_flag" "$_v"
        eq "$_verb $_flag $_vn → rc 0" "0" "$rc"
        eq "$_verb $_flag $_vn → the one key, a JSON string, verbatim" \
           "$(jq -cn --arg k "$(_pk_key "$_flag")" --arg s "$_v" '{($k): $s}')" "$(pf_payload)"
    done
  done
  # THE NUMERIC-BY-CONTRACT KEYS. pr_number / issue_number are declared `number`, and every
  # expectation here is what origin/dev sent for the same value on jq-1.7 (measured against this
  # stub): a numeric spelling goes out as a JSON number, a decorated one as the string it always
  # was. The padded legs are the jq-version pins: jq-1.7's tonumber accepts surrounding space, tab,
  # CR and LF and jq-1.8 refuses them, so the assembler trims exactly that set before the attempt.
  # Without the trim these legs pass on 1.7 and red on 1.8 — run this file under both.
  # No write may leave a card holding a pr_number that no pr_url names (agent-webhook-bridge
  # DL-429). So for the --pr legs, `patch` reads a card whose stored pr_url names the value's own
  # number, and `create-card` — a new card stores nothing — passes that pr_url in the same call
  # (PF_PRURL). The key asserted is pr_number's, so pr_ref drops the pr_url create-card sent.
  _pfread() {
      unset PF_READ_CARD; PF_PRURL=()
      [[ "$_flag" == --pr ]] || return 0
      if [[ "$_verb" == patch ]]; then
          PF_READ_CARD="$(jq -c --arg u "https://github.com/o/r/pull/$1" '.data.payload = {pr_url: $u}' <<<"$PF_CARD")"
          export PF_READ_CARD
      else
          PF_PRURL=(--pr-url "https://github.com/o/r/pull/$1")
      fi
  }
  pr_ref() { pf_payload | jq -c 'if $v == "create-card" then del(.pr_url) else . end' --arg v "$_verb"; }
  for _ref in --pr:pr_number --issue:issue_number; do
    _flag="${_ref%%:*}"; _k="${_ref#*:}"
    _pfread 178
    pf "$_verb" "$_flag" 178 "${PF_PRURL[@]}"
    eq "$_verb $_flag 178 → a JSON number"                 "{\"$_k\":178}"    "$(pr_ref)"
    _pfread 123
    pf "$_verb" "$_flag" '00123' "${PF_PRURL[@]}"
    eq "$_verb $_flag 00123 → the number 123, as on dev"   "{\"$_k\":123}"    "$(pr_ref)"
    pf "$_verb" "$_flag" ' 123 ' "${PF_PRURL[@]}"
    eq "$_verb $_flag ' 123 ' → the number 123, as on dev" "{\"$_k\":123}"    "$(pr_ref)"
    _pfread 178
    pf "$_verb" "$_flag" $'178\n' "${PF_PRURL[@]}"
    eq "$_verb $_flag \$'178\\n' → the number 178, as on dev" "{\"$_k\":178}" "$(pr_ref)"
    # The trim feeds only the number attempt: a value that is not a number after it is sent
    # exactly as passed, padding included.
    pf "$_verb" "$_flag" ' #178 ' "${PF_PRURL[@]}"
    eq "$_verb $_flag ' #178 ' → the untrimmed string, as on dev" "{\"$_k\":\" #178 \"}" "$(pr_ref)"
    pf "$_verb" "$_flag" '#178' "${PF_PRURL[@]}"
    eq "$_verb $_flag '#178' → the decorated string, as on dev" "{\"$_k\":\"#178\"}" "$(pr_ref)"
    # A ref value is decorated-integer-validated, and decoration may contain a newline: the
    # injection shape reaches this key too, and must stay inside its value.
    pf "$_verb" "$_flag" $'#178\nversion_target=evil' "${PF_PRURL[@]}"
    eq "$_verb $_flag with an embedded key=value line → no key injected" \
       "$(jq -cn --arg k "$_k" --arg s $'#178\nversion_target=evil' '{($k): $s}')" "$(pr_ref)"
  done
  unset PF_READ_CARD
  pf "$_verb" --dl DL-12
  eq "$_verb --dl DL-12 → the canonical DL string, as on dev" '{"dl_number":"DL-0012"}' "$(pf_payload)"
  # The full set, in dev's key order — the order is part of the wire bytes.
  pf "$_verb" --dl DL-93 --pr 178 --pr-url https://github.com/o/r/pull/178 --version v0.9.2 \
     --issue 300 --issue-url https://github.com/o/r/issues/300 --origin preemptive
  eq "$_verb every payload flag → dev's exact object and key order" \
     '{"dl_number":"DL-0093","pr_number":178,"pr_url":"https://github.com/o/r/pull/178","issue_number":300,"issue_url":"https://github.com/o/r/issues/300","version_target":"v0.9.2","origin":"preemptive"}' \
     "$(pf_payload)"
  _part_end ) &>"$PART_LOG" &
done

unset -f _pk_key pf_payload
unset PK_VALUES

unset -f pf pf_values _pf_home kb_stub_route _payload_flags
unset PF_CARD PF_NBSP PF_BLANKS PAYLOAD_TEXT_FLAGS PAYLOAD_REF_FLAGS PAYLOAD_CLEAR_FLAGS
unset _verb _pf_classified _pf_derived _pf_expect

_part_new "--clear"; ( _part_begin --home
# ---------------------------------------------------------------------------
echo "== patch --clear <field> — the payload fields' clearer the blank refusal made necessary (card#9420) =="
# A blank value is refused, so this flag is the deliberate way to empty one of these fields: it sends
# an explicit null, which the board's per-key merge removes, where an omitted key is left alone.
#
# THE POPULATION IS `_kbc_clearable`, the bin's one declaration; every per-field leg loops over
# it. The pin below is the ruling itself: widening the set is an acceptance change, so it reds.
# Every write leg asserts the WHOLE request body, so a stray key reds as surely as a missing null.
_clr_fields() { _kbc_clearable | awk '{print $1}'; }
eq "the clearable set is the ruled set, field → payload key" \
   "origin:origin version:version_target pr:pr_number pr-url:pr_url issue-url:issue_url" \
   "$(_kbc_clearable | awk '{printf "%s%s:%s", (NR > 1 ? " " : ""), $1, $2}')"

_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_WONT_DO=60' 'export KB_CF_VERSION_TARGET=77'
kb_stub_board_config nover 43 'export KB_STAGE_BACKLOG=48'
kb_stub_install

# The usage block restates the set as operator help text (a program prints it, so it cannot point
# at `_kbc_clearable`). The pin above does not read it; this does, over the rendered help, so a
# member added to or dropped from the declaration without the help text reds here.
kbc help patch
eq "help patch → rc 0" "0" "$rc"
eq "the usage block's --clear list names exactly the _kbc_clearable fields" \
   "$(_clr_fields | sort | paste -sd' ' -)" \
   "$(printf '%s\n' "$out" | tr '\n' ' ' \
      | sed -n -E "s/.*--clear FIELD\[,FIELD\.\.\.\] IS THE PAYLOAD FIELDS' CLEARER — ([^(]*)\(the setter.*/\1/p" \
      | tr ',' '\n' | awk 'NF {print $1}' | sort | paste -sd' ' -)"

# 505 answers the way the board does: the request's payload MERGED onto a card that already holds
# every clearable key, a null REMOVING its key. 506 answers with the card UNCHANGED — a server that
# did not clear — so the echo's raw projection can be shown to report a held value, not a
# fabricated null. The GET serves 505 as held: --pr-url without --pr reads the card for a stored
# pr_number it could diverge from (card#9846), and this card carries none.
CL_HELD='{"dl_number":"DL-0001","origin":"preemptive","version_target":"v1","pr_url":"https://github.com/o/r/pull/1","issue_url":"https://github.com/o/r/issues/1"}'
export CL_HELD
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "GET "*/tasks/505.json*)
            printf '200\n{"data":{"id":505,"name":"probe","workflow_stage_id":48,"payload":%s}}' "$CL_HELD" ;;
        "PATCH "*/tasks/505.json)
            printf '200\n'
            jq -cn --argjson b "$body" --argjson held "$CL_HELD" \
                '($held + ($b.payload // {}) | with_entries(select(.value != null))) as $p
                 | {data: ({id:505,name:"probe",workflow_stage_id:48} + ($b | del(.payload))
                           + (if ($p | length) > 0 then {payload: $p} else {} end))}' ;;
        "PATCH "*/tasks/506.json)
            printf '200\n'
            jq -cn --argjson held "$CL_HELD" '{data: {id:506,name:"probe",workflow_stage_id:48,payload:$held}}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
cl_body() { kb_stub_bodies PATCH "/tasks/${1:-505}.json" | jq -c .; }

while read -r _f _k; do
    kbc patch --task 505 --clear "$_f"
    eq "--clear $_f → rc 0"                                   "0" "$rc"
    eq "--clear $_f → the whole body is {payload: {$_k: null}}" \
       "$(jq -cn --arg k "$_k" '{payload: {($k): null}}')" "$(cl_body)"
    eq "--clear $_f → a JSON null, NOT an empty string"      '"null"' \
       "$(cl_body | jq -c --arg k "$_k" '.payload[$k] | type')"
    eq "--clear $_f → the echo SHOWS the null under payload" '[true,null]' \
       "$(jq -c --arg k "$_k" '[(.payload | has($k)), .payload[$k]]' <<<"$out")"
    # The setter exclusion, in both argument orders, decided before any request and naming the
    # flag the caller passed.
    kbc patch --task 505 "--$_f" 'a-value' --clear "$_f"
    eq "--$_f + --clear $_f → rc 2"                           "2" "$rc"
    eq "…names the setter passed and the clear" "true" \
       "$(has "--$_f and --clear $_f are mutually exclusive" "$err")"
    eq "…and NOT ONE request was issued"                      "0" "$(kb_stub_total)"
    kbc patch --task 505 --clear "$_f" "--$_f" 'a-value'
    eq "--clear $_f + --$_f (reversed) → rc 2"                "2" "$rc"
    eq "…and cost no traffic"                                 "0" "$(kb_stub_total)"
    # create-card does not take it: nothing to clear at birth.
    kbc create-card --type fr --name probe --clear "$_f"
    eq "create-card --clear $_f → rc 2, unknown arg"         "true" \
       "$([[ "$rc" == 2 ]] && has "unknown arg '--clear'" "$err")"
    eq "…and cost no traffic"                                 "0" "$(kb_stub_total)"
done < <(_kbc_clearable)

# Several fields are ONE comma list; the order is the caller's, a repeated member is one clear.
_all="$(_clr_fields | paste -sd, -)"
kbc patch --task 505 --clear "$_all"
eq "--clear <every field> → rc 0"                             "0" "$rc"
eq "…every key null, nothing else in the body" \
   '{"payload":{"origin":null,"version_target":null,"pr_number":null,"pr_url":null,"issue_url":null}}' "$(cl_body)"
eq "…and the echo shows each null, the untouched key still held" \
   '{"dl_number":"DL-0001","origin":null,"version_target":null,"pr_number":null,"pr_url":null,"issue_url":null}' \
   "$(jq -c '.payload' <<<"$out")"
kbc patch --task 505 --clear origin,origin
eq "--clear origin,origin → one clear"                        '{"payload":{"origin":null}}' "$(cl_body)"
# Clearing one field and setting ANOTHER is not an exclusion.
kbc patch --task 505 --clear origin --pr-url https://github.com/o/r/pull/9
eq "--clear origin + --pr-url → rc 0"                         "0" "$rc"
eq "…sets the one and nulls the other" \
   '{"payload":{"pr_url":"https://github.com/o/r/pull/9","origin":null}}' "$(cl_body)"

# --- the controls that make "the echo shows the null" a measurement ----------------------
kbc patch --task 506 --clear origin
eq "a server that did NOT clear → the echo shows the value it holds, not a null" \
   '"preemptive"' "$(jq -c '.payload.origin' <<<"$out")"
kbc patch --task 505 --dl DL-7
eq "a patch with no --clear → the body carries no null" '{"payload":{"dl_number":"DL-0007"}}' "$(cl_body)"
eq "…and its echo payload is the server's, no key added" \
   '{"dl_number":"DL-0007","origin":"preemptive","version_target":"v1","pr_url":"https://github.com/o/r/pull/1","issue_url":"https://github.com/o/r/issues/1"}' \
   "$(jq -c '.payload' <<<"$out")"

# --- the refusals, every one decided offline ----------------------------------------------
_accepted="$(_clr_fields | paste -sd, - | sed 's/,/, /g')"
for _bad in description pr_url version_target --origin ' origin' 'origin ' 'origin,' ',origin' ',' $'origin\nversion' 'ORIGIN'; do
    _bn="$(jq -cn --arg s "$_bad" '$s')"
    kbc patch --task 505 --clear "$_bad"
    eq "--clear $_bn → rc 2"                                  "2" "$rc"
    eq "--clear $_bn → names the accepted set"                "true" "$(has "accepted: $_accepted" "$err")"
    eq "--clear $_bn → issues NO request"                     "0" "$(kb_stub_total)"
done
kbc patch --task 505 --clear origin --clear version
eq "a second --clear → rc 2"                                  "2" "$rc"
eq "…pointing at the comma list"                              "true" "$(has '--clear was passed twice' "$err")"
eq "…and cost no traffic"                                     "0" "$(kb_stub_total)"

# --- the version_target gate, which holds a clear exactly as it holds a set -----------------
kbc --board nover patch --task 505 --clear version --dl DL-7
eq "--clear version on a board with no version field → rc 0" "0" "$rc"
eq "…warns that it is ignored"                                "true" "$(has '--clear version ignored' "$err")"
eq "…and sends no version_target key"                         '{"payload":{"dl_number":"DL-0007"}}' "$(cl_body)"
kbc --board nover patch --task 505 --clear version,origin
eq "…and a list keeps its other members"                      '{"payload":{"origin":null}}' "$(cl_body)"
kbc --board nover patch --task 505 --clear version --version v2
eq "--clear version + --version on that board → still rc 2"   "2" "$rc"
eq "…and cost no traffic"                                     "0" "$(kb_stub_total)"

# --- beside a decline: an explicit clear composes with the decline nulls, and wins over --keep-refs
kbc patch --task 505 --column wont_do --clear origin
eq "wont_do + --clear origin → decline nulls AND the clear, in one body" \
   '{"payload":{"dl_number":null,"pr_number":null,"pr_url":null,"origin":null},"workflow_stage_id":60}' \
   "$(cl_body)"
kbc patch --task 505 --column wont_do --clear pr-url
eq "wont_do + --clear pr-url → pr_url null once, no conflict" \
   '{"payload":{"dl_number":null,"pr_number":null,"pr_url":null},"workflow_stage_id":60}' \
   "$(cl_body)"
kbc patch --task 505 --column wont_do --keep-refs --clear pr-url
eq "wont_do --keep-refs + --clear pr-url → the explicit clear still rides" \
   '{"payload":{"pr_url":null},"workflow_stage_id":60}' "$(cl_body)"
# The --keep-refs notice lists what it RETAINED, so a key this call cleared must not be in it: the
# line is still printed (presence) and names only the stamps that survived (content).
eq "…and the retained notice names only the stamps NOT cleared" \
   "kbcard: --keep-refs — correlation stamps (dl_number, pr_number) retained" \
   "$(command grep 'retained' <<<"$err")"
kbc patch --task 505 --column wont_do --keep-refs --clear origin
eq "wont_do --keep-refs + --clear origin → the notice still names every correlation stamp" \
   "kbcard: --keep-refs — correlation stamps (dl_number, pr_number, pr_url) retained" \
   "$(command grep 'retained' <<<"$err")"

unset -f _clr_fields cl_body kb_stub_route
unset CL_HELD _f _k _all _accepted _bad _bn
_part_end ) &>"$PART_LOG" &

_part_new "--tags, --add-tags and --remove-tags"; ( _part_begin --home
# ---------------------------------------------------------------------------
echo "== --tags — a visually blank value is refused, not sent (card#9421) =="
# `patch --tags` REPLACES the card's whole tag list, so a $TAGS that expanded to padding would wipe
# every tag the call does not re-append. Only the WHOLE value is refused: a blank MEMBER is still
# sent, and the member legs below pin that rather than endorse it.
#
# THE POPULATION IS DERIVED: every verb whose own case block carries a `--tags)` arm. The parity
# leg reds in both directions, so a verb gaining `--tags` cannot land undriven here.
TAGS_VERBS=(create-card patch)

# _tags_verbs <bin> [flag] — the verbs (cmd_<verb> functions) that parse <flag> (default --tags).
_tags_verbs() {
    awk -v flag="${2:---tags}" '
    /^cmd_[a-z_]+[(][)] [{]/ { fn = $1; sub(/[(][)].*$/, "", fn); next }
    /^}/ { fn = "" }
    fn != "" && $0 ~ ("^[[:space:]]+" flag "[)] ") { sub(/^cmd_/, "", fn); gsub(/_/, "-", fn); print fn }
    ' "$1" | LC_ALL=C sort -u
}
_tv_derived="$(_tags_verbs "$BIN" | tr '\n' ' ')"
eq "--tags verb derivation carries real data (positive control)" "false" \
   "$([[ -z "$_tv_derived" ]] && echo true || echo false)"
eq "every verb taking --tags is driven here, and nothing driven is gone" \
   "$(printf '%s\n' "${TAGS_VERBS[@]}" | LC_ALL=C sort | tr '\n' ' ')" "$_tv_derived"

_fresh_home
# No KB_TYPE_FR: `--type fr` is tag-typed here, so create-card APPENDS `type:fr` to the list. That
# is what makes the create-card refusals discriminate: a check reading the value AFTER the append
# would see `   ,type:fr` and pass it.
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install
TG_CARD='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":["keep"]}}'
export TG_CARD
kb_stub_route() {
    case "$1 $2" in
        "POST "*/tasks.json)        printf '201\n%s' "$TG_CARD" ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "PATCH "*/tasks/*.json)     printf '200\n%s' "$TG_CARD" ;;
        "GET "*/tasks/*.json)       printf '200\n%s' "$TG_CARD" ;;
    esac
}
export -f kb_stub_route

# tg <verb> <args…> — drive a verb with only what it REQUIRES plus the flags under test. patch
# takes an EXTERNAL-ID ref on purpose: resolving it costs a lookup request, so the zero-request
# legs also red a check placed after resolve_task (e.g. inside _kbc_patch_tags).
tg() {
    local verb="$1"; shift
    case "$verb" in
        create-card) TG_METHOD=POST;  TG_PATH='/tasks.json';     kbc create-card --type fr --name probe "$@" ;;
        patch)       TG_METHOD=PATCH; TG_PATH='/tasks/505.json'; kbc patch --task ext-505 "$@" ;;
    esac
}
tg_tags() { kb_stub_bodies "$TG_METHOD" "$TG_PATH" | jq -c '.tags'; }
# tg_expect <verb> <members-json> — the list <verb> sends for those split members: create-card
# appends the tag-typed alias; patch --tags sends the members alone.
tg_expect() { jq -c --arg v "$1" 'if $v == "create-card" then . + ["type:fr"] else . end' <<<"$2"; }

TG_BLANKS=('   ' $'\t' $'\r\n' $' \t\r\n ' $'\v' $'\f' $' \v\f ')
for _verb in "${TAGS_VERBS[@]}"; do
    for _b in "${TG_BLANKS[@]}"; do
        _bn="$(jq -cn --arg s "$_b" '$s')"
        tg "$_verb" --tags "$_b"
        eq "$_verb --tags $_bn → rc 2"                         "2"    "$rc"
        eq "$_verb --tags $_bn → refused as holding no text"   "true" "$(has '--tags holds no' "$err")"
        eq "$_verb --tags $_bn → issues NO request"            "0"    "$(kb_stub_total)"
    done
    # POSITIVE CONTROLS — they make the zeros above a measurement, and each expectation is the
    # list origin/dev sent for the same value (measured against this stub): the check rewrites
    # nothing, trims no padding, and leaves the comma split exactly as it was.
    tg "$_verb" --tags '  padded , x '
    eq "$_verb --tags padded text → rc 0"                      "0" "$rc"
    eq "$_verb --tags padded text → padding survives the split" \
       "$(tg_expect "$_verb" '["  padded "," x "]')" "$(tg_tags)"
    tg "$_verb" --tags $'a\r\nb'
    eq "$_verb --tags interior CRLF → rc 0"                    "0" "$rc"
    eq "$_verb --tags interior CRLF → not folded by the check" \
       "$(tg_expect "$_verb" '["a\r\nb"]')" "$(tg_tags)"
    # The documented residue: blank is six ASCII characters, so U+00A0 is content and is sent.
    tg "$_verb" --tags $'\xc2\xa0'
    eq "$_verb --tags U+00A0-only → rc 0, a non-ASCII blank is CONTENT" "0" "$rc"
    eq "$_verb --tags U+00A0-only → sent verbatim" \
       "$(tg_expect "$_verb" "$(jq -cn --arg s $'\xc2\xa0' '[$s]')")" "$(tg_tags)"
    # ⚠ A BLANK MEMBER IS NOT IN THE RULING, and these legs pin what the wire carries TODAY, not
    # what it should: refusing or dropping one is a wider acceptance change that has not been asked.
    tg "$_verb" --tags 'a, ,b'
    eq "$_verb --tags 'a, ,b' → rc 0"                          "0" "$rc"
    eq "$_verb --tags 'a, ,b' → the blank member is still sent" \
       "$(tg_expect "$_verb" '["a"," ","b"]')" "$(tg_tags)"
    tg "$_verb" --tags 'a,'
    eq "$_verb --tags 'a,' → rc 0"                             "0" "$rc"
    eq "$_verb --tags 'a,' → the empty trailing member is still sent" \
       "$(tg_expect "$_verb" '["a",""]')" "$(tg_tags)"
    tg "$_verb" --tags ',a'
    eq "$_verb --tags ',a' → rc 0"                             "0" "$rc"
    eq "$_verb --tags ',a' → the empty leading member is still sent" \
       "$(tg_expect "$_verb" '["","a"]')" "$(tg_tags)"
done

echo "-- --add-tags / --remove-tags take --tags' refusal, and split the same way (card#10924) --"
# Only patch takes them: the board refuses the delta keys on create. Derived, so a verb gaining
# either flag reds here until it is driven.
for _df in --add-tags --remove-tags; do
    eq "$_df is parsed by patch alone" "patch " "$(_tags_verbs "$BIN" "$_df" | tr '\n' ' ')"
done
# tg_delta <flag> — the list the PATCH sent under that flag's key.
tg_delta() { kb_stub_bodies PATCH '/tasks/505.json' | jq -c --arg k "${1#--}" '.[$k | sub("-"; "_")]'; }
for _df in --add-tags --remove-tags; do
    for _b in "${TG_BLANKS[@]}"; do
        _bn="$(jq -cn --arg s "$_b" '$s')"
        tg patch "$_df" "$_b"
        eq "patch $_df $_bn → rc 2"                         "2"    "$rc"
        eq "patch $_df $_bn → refused as holding no text"   "true" "$(has "$_df holds no" "$err")"
        eq "patch $_df $_bn → issues NO request"            "0"    "$(kb_stub_total)"
    done
    # POSITIVE CONTROLS, the same values the --tags legs above send, landing under the delta key.
    tg patch "$_df" '  padded , x '
    eq "patch $_df padded text → rc 0"                      "0" "$rc"
    eq "patch $_df padded text → padding survives the split" '["  padded "," x "]' "$(tg_delta "$_df")"
    tg patch "$_df" $'\xc2\xa0'
    eq "patch $_df U+00A0-only → sent verbatim" "$(jq -cn --arg s $'\xc2\xa0' '[$s]')" "$(tg_delta "$_df")"
    tg patch "$_df" 'a, ,b'
    eq "patch $_df 'a, ,b' → the blank member is still sent" '["a"," ","b"]' "$(tg_delta "$_df")"
    tg patch "$_df" 'a,'
    eq "patch $_df 'a,' → the empty trailing member is still sent" '["a",""]' "$(tg_delta "$_df")"
    # One lookup (the ext ref) and the PATCH: the delta costs no tag read.
    tg patch "$_df" a
    eq "patch $_df → no tag read (only the ref lookup and the PATCH)" "0 1" \
       "$(kb_stub_count GET '/tasks/505.json') $(kb_stub_count PATCH '/tasks/505.json')"
    eq "patch $_df → the echo shows the card's resulting tags" '["keep"]' "$(jq -c '.tags' <<<"$out")"
done
tg patch --name probe2
eq "control: a patch touching no tag echoes no tags" "false" "$(jq 'has("tags")' <<<"$out")"

echo "-- a kanban that predates the delta keys refuses them LOUDLY: rc 1, nothing reported written --"
# Measured in kanban-board's source, not assumed: TaskMutator::validateTaskInput runs
# ValidatesStrictKeys::validateStrictArray FIRST in the update, so a board without card#10923
# answers `422 Unknown field 'add_tags'` before any write — it never silently drops the key.
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "PATCH "*/tasks/*.json)     printf '422\n%s' '{"message":"Unknown field '"'"'add_tags'"'"' is not accepted by this endpoint.","errors":{"add_tags":["Unknown field '"'"'add_tags'"'"' is not accepted by this endpoint."]}}' ;;
    esac
}
export -f kb_stub_route
tg patch --add-tags a
eq "pre-delta board: --add-tags → rc 1"                     "1"    "$rc"
eq "…prints nothing on stdout (no echo claiming a write)"   ""     "$out"
eq "…and the board's refusal names the key"                 "true" "$(has "Unknown field 'add_tags'" "$err")"

unset -f tg tg_tags tg_expect tg_delta kb_stub_route _tags_verbs
unset TG_CARD TG_METHOD TG_PATH TG_BLANKS TAGS_VERBS _df
unset _verb _b _bn _tv_derived
_part_end ) &>"$PART_LOG" &

_summary "kbcard-patch-selftest"
