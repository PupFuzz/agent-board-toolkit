#!/usr/bin/env bash
# kbcard-move-selftest.sh — what rides a stage move: `--stamp-owner`, `--partial` and `--card-start`,
# and the one-time `owner-migrate`. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

# ---------------------------------------------------------------------------
echo "== move --stamp-owner claims the card as its kanban ASSIGNEE; a finished move keeps it (card#10868) =="
# The seat working a card is the card's kanban assignee — the seat's own kanban user, read from the
# coord roster's `kanban_user_id` for this board instance (README.md § The card owner). The claim
# is its OWN `PATCH {assigned_user_id}` after a confirmed move — never a key on the move, because
# the server authorizes a stage-only PATCH as a MOVE and anything else as an UPDATE, so riding the
# move would let a refused assignment refuse the move with it. Every leg therefore asserts the
# WHOLE PATCH sequence: the move body exactly, then the claim body exactly (or its absence).
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 \
    'export KB_STAGE_IN_PROGRESS=49' \
    'export KB_STAGE_IN_REVIEW=50' \
    'export KB_STAGE_SHIPPED_TO_DEV=51' \
    'export KB_STAGE_RELEASED_TO_MAIN=52' \
    'export KB_STAGE_WONT_DO=60' \
    'export KB_STAGE_DONE=70'
kb_stub_install
OWN_CFG="$TMP/coordination.config.json"
jq -cn --arg h "$KB_STUB_HOST" \
   '{project: "acme", roster: [{name: "builder", kanban_user_id: {($h): 7}}, {name: "reviewer", kanban_user_id: {($h): 9}}, {name: "unmapped"}]}' > "$OWN_CFG"

# THE CARD IS STATE, in a file: the stub is a fresh process per request, and the claim is reported
# from a READ-BACK, so a PATCH has to change what the next read returns. KB_STUB_CARD seeds it
# (the `.data` every read answers); a 2xx PATCH merges its body in; a 2xx comment POST appends.
# KB_STUB_READ swaps the FIRST-style read (no `?trashed`) for a refusal. KB_STUB_ASSIGN_PATCH
# answers any PATCH carrying `assigned_user_id` with that status (the server's update
# authorization) while a stage-only PATCH still moves; KB_STUB_MOVE refuses the move itself.
# KB_STUB_ECHO_STAGE makes a 2xx echo name that stage instead of the requested one.
export KB_STUB_CARD_FILE="$TMP/card606.json"
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "GET "*/tasks/606.json)
            case "${KB_STUB_READ:-ok}" in
                403)    printf '403\n{"message":"This action is unauthorized."}' ;;
                nocard) printf '200\n{"ok":true}' ;;
                *)      printf '200\n'; jq -c '{data: .}' "$KB_STUB_CARD_FILE" ;;
            esac ;;
        "GET "*/tasks/606.json\?trashed=1)
            printf '200\n'; jq -c '{data: .}' "$KB_STUB_CARD_FILE" ;;
        "POST "*/tasks/606/comments.json)
            jq -c --argjson b "$body" '.comments = ((.comments // []) + [{id: 77} + $b])' "$KB_STUB_CARD_FILE" > "$KB_STUB_CARD_FILE.n" \
                && mv "$KB_STUB_CARD_FILE.n" "$KB_STUB_CARD_FILE"
            printf '201\n{"data":{"id":77}}' ;;
        "PATCH "*/tasks/606.json)
            if [[ -n "${KB_STUB_ASSIGN_PATCH:-}" ]] && jq -e 'has("assigned_user_id")' <<<"$body" >/dev/null; then
                printf '%s\n{"message":"This action is unauthorized."}' "$KB_STUB_ASSIGN_PATCH"
            elif [[ -n "${KB_STUB_MOVE:-}" ]] && jq -e 'has("workflow_stage_id")' <<<"$body" >/dev/null; then
                printf '%s\n{"message":"refused"}' "$KB_STUB_MOVE"
            else
                jq -c --argjson b "$body" '. + $b' "$KB_STUB_CARD_FILE" > "$KB_STUB_CARD_FILE.n" && mv "$KB_STUB_CARD_FILE.n" "$KB_STUB_CARD_FILE"
                printf '200\n'
                jq -c '{data: .} | if $ENV.KB_STUB_ECHO_STAGE then .data.workflow_stage_id = ($ENV.KB_STUB_ECHO_STAGE | tonumber) else . end' "$KB_STUB_CARD_FILE"
            fi ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
unset KB_STUB_CARD KB_STUB_READ KB_STUB_ASSIGN_PATCH KB_STUB_MOVE KB_STUB_ECHO_STAGE

# own <env-assignments…> -- <kbcard args…>: run kbcard with a seat declared (or not) in the env,
# against the card KB_STUB_CARD seeds (default: unassigned, in backlog).
own() {
    local envs=()
    while [[ "$1" != "--" ]]; do envs+=("$1"); shift; done
    shift
    kb_stub_reset; rc=0
    printf '%s' "${KB_STUB_CARD:-{\"id\":606,\"workflow_stage_id\":48\}}" > "$KB_STUB_CARD_FILE"
    out="$(env "${envs[@]}" "$BIN" "$@" 2>"$TMP/e")" || rc=$?
    err="$(cat "$TMP/e")"
}
SEAT=(COORD_CONFIG="$OWN_CFG" COORD_AGENT=builder)
# obodies: every PATCH body to the card, in order, key-sorted — line 1 the move, line 2 the claim.
obodies() { kb_stub_bodies PATCH /tasks/606.json | jq -cS .; }
# after <jq>: that filter over the card as the board now holds it.
after() { jq -c "$1" "$KB_STUB_CARD_FILE"; }
card() { printf '{"id":606,"workflow_stage_id":48,"assigned_user_id":%s,"tags":%s}' "$1" "${2:-[]}"; }
MOVE49='{"workflow_stage_id":49}'
CLAIM7='{"assigned_user_id":7}'

# --- the claim ----------------------------------------------------------------------------
KB_STUB_CARD="$(card null '["fr","triaged"]')" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "claim on an unassigned card → rc 0"                "0" "$rc"
eq "⭐ …the MOVE is stage-only, THEN a separate PATCH carries the assignee alone" "$MOVE49"$'\n'"$CLAIM7" "$(obodies)"
eq "…the board now names this seat's kanban user"      "7" "$(after .assigned_user_id)"
eq "…and NO tag is written: the tags are exactly as they were" '["fr","triaged"]' "$(after .tags)"
eq "…and says so, naming seat and user, from the read-back" "true" "$(has "kbcard: owner assigned: task 606 → seat 'builder' (kanban user 7) — read back" "$err")"
eq "…with the move's own echo on stdout"               "true" "$(has '"workflow_stage_id": 49' "$out")"

KB_STUB_CARD="$(card 7)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "the SAME user already assigned → rc 0, the move alone" "0|$MOVE49" "$rc|$(obodies)"
eq "…and nothing is said about an owner"               "false" "$(has 'owner' "$err")"

# --- ⭐ ANOTHER holder: warn, then TAKE, then record whom it replaced ------------------------
KB_STUB_CARD="$(card 9)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "⭐ a card held by ANOTHER seat → rc 0, moved AND taken" "0|$MOVE49"$'\n'"$CLAIM7" "$rc|$(obodies)"
eq "…warning first, naming the holder"                 "true" "$(has "kbcard: owner TAKING task 606 from seat 'reviewer' (kanban user 9) for seat 'builder' (kanban user 7)" "$err")"
eq "…and a card comment names the holder it replaced" "true" \
   "$(has "replaced the previous holder, seat 'reviewer' (kanban user 9)" "$(after '.comments[0].content')")"
KB_STUB_CARD="$(card 42)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "a PERSON's card is taken too, named by id"         "7|true" "$(after .assigned_user_id)|$(has 'kanban user 42' "$(after '.comments[0].content')")"
KB_STUB_CARD="$(card null '["fr","owner:other/reviewer"]')" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "no assignee, ANOTHER seat's legacy owner tag → taken, the tag named, the tag left alone" "7|true|[\"fr\",\"owner:other/reviewer\"]" \
   "$(after .assigned_user_id)|$(has 'legacy owner tag owner:other/reviewer' "$(after '.comments[0].content')")|$(after .tags)"

# --- a refused or unconfirmed MOVE gets no claim --------------------------------------------
KB_STUB_ASSIGN_PATCH=403 KB_STUB_CARD="$(card null)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "⭐ assignment REFUSED → rc 0 (the move is the verb), the move landed first" "0|$MOVE49"$'\n'"$CLAIM7" "$rc|$(obodies)"
eq "…NOT assigned, with the status"                    "true" "$(has 'kbcard: owner NOT assigned on task 606 — HTTP 403' "$err")"
KB_STUB_MOVE=403 KB_STUB_CARD="$(card null)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "a REFUSED move → rc 1, and no claim for a move that did not happen" "1|$MOVE49|0" "$rc|$(obodies)|$(kb_stub_count GET /tasks/606.json)"
KB_STUB_ECHO_STAGE=99 KB_STUB_CARD="$(card null)" own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
eq "⭐ a move whose echo names ANOTHER stage → rc 1, and no claim" "1|$MOVE49|0" "$rc|$(obodies)|$(kb_stub_count GET /tasks/606.json)"

# --- ⭐ a seat with no mapping: the move, no claim, the missing mapping NAMED, no guess -------
KB_STUB_CARD="$(card null)" own "COORD_CONFIG=$OWN_CFG" COORD_AGENT=unmapped -- move --task 606 --column in_progress --stamp-owner
eq "⭐ a seat whose roster entry has no kanban_user_id → rc 0, the move alone" "0|$MOVE49" "$rc|$(obodies)"
eq "…naming the missing field and the instance it is keyed by" "true|true" \
   "$(has "roster entry 'unmapped'" "$err")|$(has "\"$KB_STUB_HOST\": <kanban user id>" "$err")"
eq "…and never reads the card for a claim it cannot make" "0" "$(kb_stub_count GET /tasks/606.json)"
KB_STUB_CARD="$(card null)" own "COORD_CONFIG=$OWN_CFG" COORD_AGENT=ghost -- move --task 606 --column in_progress --stamp-owner
eq "COORD_AGENT outside the roster → the move alone, saying why" "$MOVE49|true" "$(obodies)|$(has "COORD_AGENT 'ghost' is not a roster[].name" "$err")"
KB_STUB_CARD="$(card null)" own COORD_AGENT=builder -- move --task 606 --column in_progress --stamp-owner
eq "COORD_CONFIG unset and no default config → the move alone, saying so" "$MOVE49|true" \
   "$(obodies)|$(has 'COORD_CONFIG is unset and there is no readable coord config at the default path' "$err")"
mkdir -p "$HOME/.config/coord"; cp "$OWN_CFG" "$HOME/.config/coord/coordination.config.json"
KB_STUB_CARD="$(card null)" own COORD_AGENT=builder -- move --task 606 --column in_progress --stamp-owner
eq "COORD_CONFIG unset, the coord default present → claims from it" "$MOVE49"$'\n'"$CLAIM7" "$(obodies)"
rm -f "$HOME/.config/coord/coordination.config.json"

for _r in 403 nocard; do
    KB_STUB_READ=$_r own "${SEAT[@]}" -- move --task 606 --column in_progress --stamp-owner
    eq "card read $_r → rc 0, the move alone, saying the card could not be read" "0|$MOVE49|true" \
       "$rc|$(obodies)|$(has 'owner NOT assigned on task 606 — the card could not be read' "$err")"
done

# --- a plain move is not a writer, and a claim beside a terminal column is refused ---------
KB_STUB_CARD="$(card 9)" own "${SEAT[@]}" -- move --task 606 --column in_progress
eq "a move WITHOUT --stamp-owner sends the move alone, and reads nothing" "$MOVE49|0" "$(obodies)|$(kb_stub_count GET /tasks/606.json)"
for _tc in shipped_to_dev released_to_main wont_do done; do
    own "${SEAT[@]}" -- move --task 606 --column "$_tc" --stamp-owner
    eq "--stamp-owner beside finished $_tc → rc 2 before any request, as a FINISHED column" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has "$_tc is a finished column" "$err")"
done

# --- ⭐ A FINISHED move KEEPS the assignee and the tags: nothing is cleared -------------------
# The assignee on a finished card is the record of who did the work (operator ruling, card#10868
# Q2), so a move into ANY finished column is the stage write alone — no assignee clear on the move,
# no tag write after it — and the card reads back still naming its assignee.
KB_STUB_CARD="$(card 9 '["fr","owner:acme/builder","triaged"]')" own -- move --task 606 --column shipped_to_dev
eq "⭐ move → shipped_to_dev: ONE PATCH, the stage alone" "0|"'{"workflow_stage_id":51}' "$rc|$(obodies)"
eq "…the assignee and every tag are still on the card" '9|["fr","owner:acme/builder","triaged"]' "$(after .assigned_user_id)|$(after .tags)"
eq "…and nothing is said about an assignment or an owner" "false|false" "$(has 'assignment' "$err")|$(has 'owner' "$err")"
KB_STUB_CARD="$(card 9 '["owner:acme/builder"]')" own -- move --task 606 --column released_to_main
eq "move → released_to_main keeps them too"           '{"workflow_stage_id":52}|9' "$(obodies)|$(after .assigned_user_id)"
KB_STUB_CARD="$(card 9 '["owner:acme/builder"]')" own -- move --task 606 --column wont_do
eq "move → wont_do: the decline stamps clear, the assignee does not" \
   '{"payload":{"dl_number":null,"pr_number":null,"pr_url":null},"workflow_stage_id":60}|9' "$(obodies)|$(after .assigned_user_id)"
KB_STUB_CARD="$(card 9 '["owner:acme/builder"]')" own -- patch --task 606 --column shipped_to_dev
eq "patch --column shipped_to_dev keeps them"         '{"workflow_stage_id":51}|9' "$(obodies)|$(after .assigned_user_id)"
KB_STUB_CARD="$(card 9 '["owner:acme/builder"]')" own -- patch --task 606 --column released_to_main --triaged
eq "patch --column released_to_main --triaged: the patch as asked, and nothing after it" \
   '{"tags":["owner:acme/builder","triaged"],"workflow_stage_id":52}' "$(obodies)"
KB_STUB_CARD="$(card null)" own -- patch --task 606 --column shipped_to_dev --assign 9
eq "an explicit --assign beside a finished column is written as asked" '{"assigned_user_id":9,"workflow_stage_id":51}' "$(obodies)"
KB_STUB_CARD="$(card 9)" own -- move --task 606 --column in_review
eq "a non-finished move is the stage alone too"        '{"workflow_stage_id":50}|0' "$(obodies)|$(kb_stub_count GET /tasks/606.json)"

# --- a kbcard beside a lib that predates the claim refuses --stamp-owner BEFORE the move ------
_ostale="$(_bin_beside_stale_lib "$TMP/stale-owner-claim" "$BIN" kb_owner_claim)"
KB_STUB_CARD="$(card null)"; printf '%s' "$KB_STUB_CARD" > "$KB_STUB_CARD_FILE"; kb_stub_reset; rc=0
out="$(env "${SEAT[@]}" "$_ostale" move --task 606 --column in_progress --stamp-owner 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
eq "⭐ lib without kb_owner_claim: move --stamp-owner → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
eq "…naming the function and the fix"                  "true|true" \
   "$(has 'kb_owner_claim is not defined' "$err")|$(has 're-vendor the lib with this kbcard' "$err")"
KB_STUB_CARD="$(card null)"; printf '%s' "$KB_STUB_CARD" > "$KB_STUB_CARD_FILE"; kb_stub_reset; rc=0
out="$(env "${SEAT[@]}" "$_ostale" move --task 606 --column in_progress 2>"$TMP/e")" || rc=$?
eq "…while a move WITHOUT --stamp-owner beside the same lib still moves" "0|$MOVE49" "$rc|$(obodies)"

unset -f own obodies after card kb_stub_route
unset KB_STUB_CARD KB_STUB_READ KB_STUB_ASSIGN_PATCH KB_STUB_MOVE KB_STUB_ECHO_STAGE KB_STUB_CARD_FILE OWN_CFG SEAT MOVE49 CLAIM7 _r _tc _ostale

echo "== move / patch --partial — the terminal:partial marker rides the stage write (card#10140) =="
# A card that reaches a finished column with declared work outstanding carries ONE tag,
# `terminal:partial` (README.md § The terminal:partial marker), which a release sweep holds. The tag
# rides the stage PATCH as the board's `add_tags` key — one transaction on the server, so the card
# lands marked or does not move — then it is READ BACK and the reason posted as a card comment.
# The card is STATE in a file, and a 2xx PATCH applies add_tags the way the board does (append,
# no duplicate), so the read-back reads what the write stored rather than a canned agreement.
_fresh_home
kb_stub_board_config dev 42 \
    'export KB_STAGE_IN_PROGRESS=49' \
    'export KB_STAGE_IN_REVIEW=50' \
    'export KB_STAGE_SHIPPED_TO_DEV=51' \
    'export KB_STAGE_RELEASED_TO_MAIN=52' \
    'export KB_STAGE_WONT_DO=60' \
    'export KB_STAGE_DONE=70'
kb_stub_install
export KB_PCARD="$TMP/pcard.json"
# Knobs, each scoped to ONE leg of the call:
#   KB_STUB_MOVE      a PATCH carrying workflow_stage_id answers this status, nothing stored
#   KB_STUB_DROP      a PATCH answers 200 and stores the stage but NOT the tag — a success that
#                     stored nothing of the marker, which only the read-back can tell
#   KB_STUB_PATCH     EVERY PATCH answers this status, nothing stored (a stage-less one included)
#   KB_STUB_REREAD    the `?trashed=1` read-back answers 403, or `transport` (no status at all)
#   KB_STUB_REREAD_FROM  …only from the Nth `?trashed=1` read of the run on (1 = the tag's own
#                     read-back, 2 = the comment's), so the comment's read-back can fail alone
#   KB_STUB_READ      the plain card read (patch's current-column read) answers 403
#   KB_STUB_COMMENT   the comment POST answers this status, or `transport` (no status at all)
kb_stub_route() {
    local method="$1" url="$2" body="$3" _nre
    case "$method $url" in
        "GET "*/tasks/606.json\?trashed=1)
            _nre="$(awk -F'\t' '$1 == "GET" && index($2, "?trashed=1")' "$KB_STUB_LOG" | wc -l | tr -d ' ')"
            [[ "$_nre" -ge "${KB_STUB_REREAD_FROM:-1}" ]] || { printf '200\n'; jq -c '{data: .}' "$KB_PCARD"; return 0; }
            case "${KB_STUB_REREAD:-}" in
                403)       printf '403\n{"message":"This action is unauthorized."}' ;;
                transport) printf '!curl 7' ;;
                *)         printf '200\n'; jq -c '{data: .}' "$KB_PCARD" ;;
            esac ;;
        "GET "*/tasks/606.json)
            if [[ "${KB_STUB_READ:-}" == 403 ]]; then printf '403\n{"message":"This action is unauthorized."}'
            else printf '200\n'; jq -c '{data: .}' "$KB_PCARD"; fi ;;
        "PATCH "*/tasks/606.json)
            if [[ -n "${KB_STUB_PATCH:-}" ]]; then printf '%s\n{"message":"This action is unauthorized."}' "$KB_STUB_PATCH"; return 0; fi
            if [[ -n "${KB_STUB_MOVE:-}" ]] && jq -e 'has("workflow_stage_id")' <<<"$body" >/dev/null; then
                printf '%s\n{"message":"refused"}' "$KB_STUB_MOVE"; return 0
            fi
            if [[ -n "${KB_STUB_DROP:-}" ]]; then body="$(jq -c 'del(.add_tags)' <<<"$body")"; fi
            jq -c --argjson b "$body" '
                (. + ($b | del(.add_tags, .remove_tags)))
                | .tags = (((.tags // []) - ($b.remove_tags // []))
                           | reduce ($b.add_tags // [])[] as $t (.; if index($t) then . else . + [$t] end))' \
                "$KB_PCARD" > "$KB_PCARD.n" && mv "$KB_PCARD.n" "$KB_PCARD"
            printf '200\n'; jq -c '{data: .}' "$KB_PCARD" ;;
        "POST "*/tasks/606/comments.json)
            if [[ "${KB_STUB_COMMENT:-}" == transport ]]; then printf '!curl 52'; return 0; fi
            if [[ -n "${KB_STUB_COMMENT:-}" ]]; then printf '%s\n{"message":"refused"}' "$KB_STUB_COMMENT"; return 0; fi
            jq -c --argjson b "$body" '.comments = ((.comments // []) + [{id: 77} + $b])' "$KB_PCARD" > "$KB_PCARD.n" \
                && mv "$KB_PCARD.n" "$KB_PCARD"
            printf '201\n{"data":{"id":77}}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
unset KB_STUB_MOVE KB_STUB_PATCH KB_STUB_DROP KB_STUB_REREAD KB_STUB_REREAD_FROM KB_STUB_READ KB_STUB_COMMENT

# pk <stage> <tags-json> <kbcard args…> — seed the card, run the REAL bin.
pk() {
    printf '{"id":606,"name":"probe","workflow_stage_id":%s,"tags":%s}' "$1" "$2" > "$KB_PCARD"; shift 2
    kbc "$@"
}
pbodies() { kb_stub_bodies PATCH /tasks/606.json | jq -cS .; }
pafter() { jq -c "$1" "$KB_PCARD"; }
# preads: the PLAIN card reads (kb_stub_count matches a URL substring, so it would count the
# `?trashed=1` read-backs too).
preads() { awk -F'\t' '$1 == "GET" && $2 ~ /\/tasks\/606\.json$/' "$KB_STUB_LOG" | wc -l | tr -d ' '; }
REASON='the docs half is still outstanding'
PMOVE51='{"add_tags":["terminal:partial"],"workflow_stage_id":51}'

# --- ⭐ the write: ONE PATCH carrying the stage AND the tag, read back, then the comment ----------
pk 49 '["fr","triaged"]' move --task 606 --column shipped_to_dev --partial "$REASON"
eq "move --partial → shipped_to_dev → rc 0"            "0" "$rc"
eq "⭐ ONE PATCH: the stage and add_tags together — no second tag write, no whole list" "$PMOVE51" "$(pbodies)"
eq "⭐ …the card is in the column AND carries every tag it had, plus the marker" \
   '51|["fr","triaged","terminal:partial"]' "$(pafter .workflow_stage_id)|$(pafter .tags)"
eq "…the tag is READ BACK (one ?trashed=1 read for the tag, one for the comment)" "2" "$(kb_stub_count GET '/tasks/606.json?trashed=1')"
eq "…said on stderr"                                   "true" "$(has 'move on task 606: terminal:partial written, and read back on the card' "$err")"
eq "⭐ the reason is ONE card comment, naming the marker" \
   "1|\"terminal:partial — $REASON\"" "$(kb_stub_count POST /tasks/606/comments.json)|$(pafter '.comments[0].content')"
eq "…its id on stderr"                                 "true" "$(has 'the reason is on the card as comment 77' "$err")"
eq "stdout is the move's echo alone — no comment id"   '{"id":606,"name":"probe","workflow_stage_id":51}' "$(jq -c . <<<"$out")"
eq "no plain card read was made (the move needs none)" "0" "$(preads)"

for _fc in released_to_main wont_do "done"; do
    pk 51 '["fr"]' move --task 606 --column "$_fc" --keep-refs --partial "$REASON"
    eq "move --partial → finished $_fc → rc 0, marked" "0|true" "$rc|$(has '"terminal:partial"' "$(pafter .tags)")"
done

pk 49 '["fr"]' patch --task 606 --column released_to_main --partial "$REASON"
eq "patch --column released_to_main --partial → rc 0, ONE PATCH carrying both" \
   '0|{"add_tags":["terminal:partial"],"workflow_stage_id":52}|1' "$rc|$(pbodies)|$(kb_stub_count POST /tasks/606/comments.json)"
pk 51 '["fr"]' patch --task 606 --partial "$REASON"
eq "⭐ patch --partial with NO --column on a card ALREADY finished → rc 0, the tag alone" \
   '0|{"add_tags":["terminal:partial"]}|51|1' "$rc|$(pbodies)|$(pafter .workflow_stage_id)|$(preads)"
pk 51 '["fr"]' patch --task 606 --partial "$REASON" --add-tags x --triaged
eq "patch --partial composes with --add-tags / --triaged in the one delta" \
   '0|["x","terminal:partial","triaged"]' "$rc|$(jq -c '.add_tags' <<<"$(pbodies)")"
pk 51 '["terminal:partial","fr"]' patch --task 606 --partial "$REASON"
eq "already marked → rc 0 (the board's no-op), and the new reason is still commented" \
   '0|["terminal:partial","fr"]|1' "$rc|$(pafter .tags)|$(kb_stub_count POST /tasks/606/comments.json)"

# --- ⭐ rc 2: a column that is not finished, no text, a whole-list flag — before ANY request -------
for _args in "move --task 606 --column in_review" "move --task 606 --column in_progress" \
             "patch --task 606 --column in_review"; do
    # shellcheck disable=SC2086
    pk 49 '["fr"]' $_args --partial "$REASON"
    eq "⭐ $_args --partial → rc 2 before any request" "2|0" "$rc|$(kb_stub_total)"
done
eq "…naming the rule and the finished set"             "true|true" \
   "$(has 'is not a finished column (shipped_to_dev released_to_main wont_do done)' "$err")|$(has '--partial marks a card that is FINISHED' "$err")"
for _blank in '   ' $'\t\n'; do
    pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$_blank"
    eq "a reason with no text → rc 2 before any request" "2|0|true" "$rc|$(kb_stub_total)|$(has '--partial holds no' "$err")"
done
for _wl in "--tags a" "--type fr"; do
    # shellcheck disable=SC2086
    pk 51 '["fr"]' patch --task 606 --partial "$REASON" $_wl
    eq "patch --partial beside ${_wl%% *} → rc 2 before any request, naming --partial" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has "--partial and ${_wl%% *} are mutually exclusive" "$err")"
done
# THE NEGATIVE CONTROL for the column refusals above: the same call on a finished column writes.
pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
eq "control: a finished column writes"                 "0|$PMOVE51" "$rc|$(pbodies)"

# --- patch with no --column: the card's CURRENT column decides, from ONE read -------------------
pk 50 '["fr"]' patch --task 606 --partial "$REASON"
eq "⭐ patch --partial on a card NOT in a finished column → rc 2 after the read, NOTHING written" \
   "2|0|1|true" "$rc|$(kb_stub_count PATCH /tasks/606.json)|$(preads)|$(has "the card is in column 'in_review' (stage 50), which is not a finished column" "$err")"
KB_STUB_READ=403 pk 51 '["fr"]' patch --task 606 --partial "$REASON"
eq "patch --partial whose current-column read fails → rc 1, nothing written" \
   "1|0|true" "$rc|$(kb_stub_count PATCH /tasks/606.json)|$(has 'current column could not be read' "$err")"

# --- a marker that did NOT land is the verb's rc, never a quiet line under rc 0 -----------------
KB_STUB_MOVE=403 pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
eq "⭐ the combined write REFUSED → rc 1, the card NOT moved and NOT marked, no comment" \
   '1|49|["fr"]|0' "$rc|$(pafter .workflow_stage_id)|$(pafter .tags)|$(kb_stub_count POST /tasks/606/comments.json)"
# A 401/403 there is the token's ROLE, and the tempting retry — the same move without --partial —
# is the one that lands the card finished and unmarked. The refusal must say both.
eq "⭐ …a 403 names the task.update need, and warns against retrying without --partial" "true|true|true" \
   "$(has 'HTTP 403 is a POLICY refusal of the --partial write — the card was NOT moved and NOT marked' "$err")|$(has 'needs `task.update` (a plain move needs only `task.move`)' "$err")|$(has 'Do NOT retry without --partial: that move would land the card finished and UNMARKED, and the next release sweep would promote it' "$err")"
KB_STUB_PATCH=403 pk 51 '["fr"]' patch --task 606 --partial "$REASON"
eq "a 403 on a stage-less patch --partial → rc 1, says NOTHING was written (no move to deny)" "1|true|false" \
   "$rc|$(has 'refusal of the --partial write — nothing was written' "$err")|$(has 'NOT moved' "$err")"
KB_STUB_MOVE=403 pk 49 '["fr"]' move --task 606 --column shipped_to_dev
eq "control: a plain move's 403 carries no --partial line" "1|false" "$rc|$(has '--partial write' "$err")"
KB_STUB_DROP=1 pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
eq "⭐ a 2xx that stored no tag → rc 1 HARD FAILURE, off the READ-BACK" "1|true" \
   "$rc|$(has 'HARD FAILURE — the write carrying terminal:partial answered 2xx, and the card does not carry the tag on a re-read' "$err")"
eq "…the move's echo is still on stdout (the move DID land)" "51" "$(jq -r .workflow_stage_id <<<"$out")"
eq "…and no comment claims a marker that is not there"  "0" "$(kb_stub_count POST /tasks/606/comments.json)"
for _rr in 403 transport; do
    KB_STUB_REREAD=$_rr pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
    eq "the read-back $_rr → rc 3 UNVERIFIED, no comment" "3|true|0" \
       "$rc|$(has 'UNVERIFIED WRITE' "$err")|$(kb_stub_count POST /tasks/606/comments.json)"
done
# ⭐ THE COMMENT NEVER CHANGES THE RC once the tag is read back (ruling): the card is held, so rc 1
# keeps meaning only "not marked". A refused comment warns and names the exact command that posts the
# reason; one that may have been posted warns to look first. Both are rc 0.
_retry="kbcard comment --task 606 --content $(printf '%q' "terminal:partial — $REASON")"
_look="may or may not have been posted (cause above). This exit code is the write's, not the comment's. Look for the reason first with: kbcard comments --task 606 — and only if it is missing, post it with: $_retry"
KB_STUB_COMMENT=403 pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
eq "⭐ a comment REFUSED after the tag is confirmed → rc 0, the card marked, the move's echo on stdout" \
   '0|true|51' "$rc|$(has '"terminal:partial"' "$(pafter .tags)")|$(jq -r .workflow_stage_id <<<"$out")"
eq "…a WARNING that the card is marked and held but the reason is missing" "true" \
   "$(has 'WARNING — move on task 606: the card IS marked terminal:partial (read back above) and a release sweep will hold it, but the reason comment was NOT posted' "$err")"
eq "…naming the exact command that posts it"          "true" "$(has "Post the reason with: $_retry" "$err")"
eq "witness: that command really posts the reason" "0|1|\"terminal:partial — $REASON\"" \
   "$(KB_STUB_COMMENT='' eval "kbc ${_retry#kbcard }"; echo "$rc")|$(kb_stub_count POST /tasks/606/comments.json)|$(pafter '.comments[0].content')"
for _rr in 403 transport; do
    KB_STUB_REREAD=$_rr KB_STUB_REREAD_FROM=2 pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
    eq "⭐ the tag confirmed, the COMMENT's read-back $_rr → rc 0, look first, not rc 3" "0|1|true|false" \
       "$rc|$(kb_stub_count POST /tasks/606/comments.json)|$(has "$_look" "$err")|$(has 'Post the reason with:' "$err")"
done
for _rr in transport 503; do
    KB_STUB_COMMENT=$_rr pk 49 '["fr"]' move --task 606 --column shipped_to_dev --partial "$REASON"
    eq "⭐ the comment's answer lost ($_rr) → rc 0, look first, and no line says just to post it" "0|1|true|false|false" \
       "$rc|$(kb_stub_count POST /tasks/606/comments.json)|$(has "$_look" "$err")|$(has 'Post the reason with:' "$err")|$(has 'was NOT posted' "$err")"
done

# --- a lib older than this kbcard: refused before the move, never after it -----------------------
_pstale="$TMP/stale-partial"; mkdir -p "$_pstale"
cp "$(readlink -f "$BIN")" "$_pstale/"; sed '/^KB_PARTIAL_TAG=/d' "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" > "$_pstale/_kb-board-lib.sh"
eq "witness: the stale lib really lacks the constant"  "0" "$(command grep -c '^KB_PARTIAL_TAG=' "$_pstale/_kb-board-lib.sh")"
printf '{"id":606,"workflow_stage_id":49,"tags":["fr"]}' > "$KB_PCARD"
kb_stub_reset; rc=0; "$_pstale/kbcard" move --task 606 --column shipped_to_dev --partial "$REASON" >/dev/null 2>"$TMP/e" || rc=$?
eq "⭐ a lib without KB_PARTIAL_TAG → rc 2 before any request, the move NOT made" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'KB_PARTIAL_TAG is not defined' "$(cat "$TMP/e")")"
kb_stub_reset; rc=0; "$_pstale/kbcard" move --task 606 --column shipped_to_dev >/dev/null 2>&1 || rc=$?
eq "control: that stale bin, without --partial, still moves" '0|{"workflow_stage_id":51}' "$rc|$(pbodies)"

unset -f pk pbodies pafter preads kb_stub_route
unset KB_PCARD REASON PMOVE51 _args _blank _fc _wl _rr _pstale _retry _look

echo "== owner-migrate — the one-time owner:* tag → assignee migration, dry-run by default (card#10868) =="
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_IN_PROGRESS=49' 'export KB_STAGE_SHIPPED_TO_DEV=51'
kb_stub_install
MIG_CFG="$TMP/coordination.config.json"
jq -cn --arg h "$KB_STUB_HOST" \
   '{project: "acme", roster: [{name: "builder", kanban_user_id: {($h): 7}}, {name: "reviewer", kanban_user_id: {($h): 9}}, {name: "unmapped"}]}' > "$MIG_CFG"
# THE BOARD IS STATE: one file per card, so a write changes what the next read returns. The seed
# covers every class, and one card of each shape the classifier must NOT count.
export MIG_DIR="$TMP/mig"
mig_seed() {
    rm -rf "$MIG_DIR"; mkdir -p "$MIG_DIR"
    local c
    for c in \
        '{"id":810,"workflow_stage_id":49,"assigned_user_id":null,"tags":["fr","owner:acme/builder"]}' \
        '{"id":809,"workflow_stage_id":51,"assigned_user_id":null,"tags":["owner:acme/reviewer"]}' \
        '{"id":808,"workflow_stage_id":49,"assigned_user_id":null,"tags":["owner:acme/unmapped"]}' \
        '{"id":807,"workflow_stage_id":49,"assigned_user_id":null,"tags":["owner:elsewhere/builder"]}' \
        '{"id":806,"workflow_stage_id":49,"assigned_user_id":null,"tags":["owner:acme/builder","owner:acme/reviewer"]}' \
        '{"id":805,"workflow_stage_id":51,"assigned_user_id":7,"tags":["owner:acme/builder"]}' \
        '{"id":804,"workflow_stage_id":49,"assigned_user_id":42,"tags":["owner:acme/reviewer"]}' \
        '{"id":803,"workflow_stage_id":49,"assigned_user_id":null,"tags":["fr"]}' \
        '{"id":802,"workflow_stage_id":49,"assigned_user_id":null,"tags":["x-owner:acme/builder"]}' \
        '{"id":801,"workflow_stage_id":49,"assigned_user_id":null,"tags":["owner:nobody"]}' \
        '{"id":800,"workflow_stage_id":49,"assigned_user_id":null}'; do
        jq -c . <<<"$c" > "$MIG_DIR/$(jq -r .id <<<"$c").json"
    done
}
# KB_STUB_MIG_PATCH: 403 refuses the assignment write; noapply answers 2xx and changes nothing.
# KB_STUB_MIG_RACE=<id>: that card's FRESH read (not the board scan) answers it assigned to 99.
kb_stub_route() {
    local method="$1" url="$2" body="$3" id
    case "$method $url" in
        "GET "*/tasks/search.json*)
            printf '200\n'
            jq -cs '{data: (sort_by(-.id)), links: {}, meta: {last_page: 1, total: length}}' "$MIG_DIR"/*.json ;;
        "GET "*/tasks/*.json*)
            id="${url##*/tasks/}"; id="${id%%.json*}"
            printf '200\n'
            if [[ "${KB_STUB_MIG_RACE:-}" == "$id" && "$url" != *trashed* ]]; then
                jq -c '{data: (. + {assigned_user_id: 99})}' "$MIG_DIR/$id.json"
            else
                jq -c '{data: .}' "$MIG_DIR/$id.json"
            fi ;;
        "PATCH "*/tasks/*.json)
            id="${url##*/tasks/}"; id="${id%%.json*}"
            case "${KB_STUB_MIG_PATCH:-ok}" in
                403)     printf '403\n{"message":"This action is unauthorized."}' ;;
                noapply) printf '200\n'; jq -c '{data: .}' "$MIG_DIR/$id.json" ;;
                *)       jq -c --argjson b "$body" '. + $b' "$MIG_DIR/$id.json" > "$MIG_DIR/$id.n" && mv "$MIG_DIR/$id.n" "$MIG_DIR/$id.json"
                         printf '200\n'; jq -c '{data: .}' "$MIG_DIR/$id.json" ;;
            esac ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
mig() { kb_stub_reset; rc=0; out="$(COORD_CONFIG="$MIG_CFG" "$BIN" "$@" 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"; }
row() { jq -c --argjson id "$1" ".cards[] | select(.id == \$id) | $2" <<<"$out"; }

# --- the dry run: classify, count, write NOTHING ------------------------------------------
mig_seed; mig owner-migrate
eq "dry run → rc 0"                                   "0" "$rc"
eq "⭐ …and NOT ONE write"                             "0" "$(kb_stub_count PATCH /tasks/)"
eq "…the owner-tagged population is the cards with an owner:* tag (a tag merely containing it is not one)" \
   '[801,804,805,806,807,808,809,810]' "$(jq -c '[.cards[].id]' <<<"$out")"
eq "⭐ counts: 6 carry ONLY the tag, and the classes partition them" \
   '{"owner_tagged":8,"tag_only":6,"migratable":2,"unmapped":3,"ambiguous":1,"assigned":2,"assigned_differs":1,"outcomes":{"would-assign":2}}' \
   "$(jq -c .counts <<<"$out")"
eq "a tag-only mapped card → migratable to its seat's user, would-assign" \
   '["migratable",7,"builder","would-assign"]' "$(row 810 '[.class, .target_user_id, .seat, .outcome]')"
eq "…a FINISHED card migrates too (the assignee records who did the work)" '["migratable",9]' "$(row 809 '[.class, .target_user_id]')"
eq "a seat with no kanban_user_id → unmapped, saying so"  '"unmapped"|true' \
   "$(row 808 .class)|$(has 'has no kanban_user_id object' "$(row 808 .why)")"
eq "another project's tag → unmapped, naming both projects" 'true' "$(has "the tag names project \\\"elsewhere\\\", and this roster is project \\\"acme\\\"" "$(row 807 .why)")"
eq "a malformed tag → unmapped"                          '"unmapped"' "$(row 801 .class)"
eq "two owner tags → ambiguous, no target"               '["ambiguous",null]' "$(row 806 '[.class, .target_user_id]')"
eq "an assigned card agreeing with its tag → assigned, not differing" '["assigned",false,null]' "$(row 805 '[.class, .differs, .outcome]')"
eq "an assigned card whose tag names ANOTHER user → differs"  '["assigned",true]' "$(row 804 '[.class, .differs]')"
eq "the summary says the tag-only figure in words, and that nothing was written" "true|true" \
   "$(has '6 carry ONLY the tag' "$err")|$(has 'DRY RUN — nothing was written' "$err")"

# --- --apply: exactly the migratable cards, the assignee alone, from a read-back -------------
mig_seed; mig owner-migrate --apply
eq "--apply → rc 0"                                   "0" "$rc"
eq "⭐ …writes {assigned_user_id} ALONE, to the migratable cards and no others" \
   $'/tasks/809.json\t{"assigned_user_id":9}\n/tasks/810.json\t{"assigned_user_id":7}' \
   "$(kb_stub_lines PATCH /tasks/ | cut -f2,3 | sed 's#^.*\(/tasks/\)#\1#' | sort)"
eq "…each outcome is from a read-back"                '{"assigned":2}' "$(jq -c .counts.outcomes <<<"$out")"
eq "…the tags are untouched"                          '["fr","owner:acme/builder"]' "$(jq -c .tags "$MIG_DIR/810.json")"
mig owner-migrate
eq "⭐ a dry run AFTER the migration re-measures: tag_only falls by the cards it assigned" \
   '4|0' "$(jq -c .counts.tag_only <<<"$out")|$(jq -c .counts.migratable <<<"$out")"

mig_seed; KB_STUB_MIG_PATCH=403 mig owner-migrate --apply
eq "a REFUSED write → rc 1, outcome refused, the status named" "1|true|true" \
   "$rc|$(has '"refused":2' "$(jq -c .counts.outcomes <<<"$out")")|$(has 'NOT assigned — HTTP 403' "$err")"
mig_seed; KB_STUB_MIG_PATCH=noapply mig owner-migrate --apply
eq "⭐ a 2xx the board did not apply → rc 1, not-applied (the read-back, not the status)" '1|{"not-applied":2}' \
   "$rc|$(jq -c .counts.outcomes <<<"$out")"
mig_seed; KB_STUB_MIG_RACE=810 mig owner-migrate --apply
eq "⭐ a card assigned since the scan is SKIPPED, never overwritten" '0|"assigned-since-scan"|null' \
   "$rc|$(row 810 .outcome)|$(jq -c .assigned_user_id "$MIG_DIR/810.json")"
eq "…and the other card still migrates"               '"assigned"' "$(row 809 .outcome)"

# --- refusals before any request ----------------------------------------------------------
kb_stub_reset; rc=0; out="$(COORD_CONFIG="$TMP/absent.json" "$BIN" owner-migrate 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
eq "no coord config → rc 2, NO request, naming the file" "2|0|true" "$rc|$(kb_stub_total)|$(has "$TMP/absent.json" "$err")"
mig owner-migrate --bogus
eq "an unknown flag → rc 2, no request"               "2|0" "$rc|$(kb_stub_total)"

# THE PROJECT IS READ AS THE FRAMEWORK WRITES IT — the lib's project_name, shared with the claim:
# `project` as {"name": …} classifies exactly as the string form does.
jq '.project = {name: .project}' "$MIG_CFG" > "$MIG_CFG.obj" && mv "$MIG_CFG.obj" "$MIG_CFG"
mig_seed; mig owner-migrate
eq "⭐ object-form project: the same classes as the string form" \
   '{"owner_tagged":8,"tag_only":6,"migratable":2,"unmapped":3,"ambiguous":1,"assigned":2,"assigned_differs":1,"outcomes":{"would-assign":2}}' \
   "$(jq -c .counts <<<"$out")"

# THE ROSTER'S uid SHAPE IS THE LIB'S seat_uid_verdict (card#10868): an integral id this jq does
# not write as plain digits (jq 1.7 keeps `7.0`) is a refused mapping here too — unmapped, saying
# why — never a target this run would PATCH as `7.0`. The expected answer is read from jq itself.
jq -c --arg h "$KB_STUB_HOST" '.roster[0].kanban_user_id[$h] = "@F@"' "$MIG_CFG" | sed 's/"@F@"/7.0/' > "$MIG_CFG.f" && mv "$MIG_CFG.f" "$MIG_CFG"
mig_seed; mig owner-migrate
if [[ "$(jq -c . <<<'7.0')" == 7 ]]; then
    eq "a roster id 7.0 this jq writes as 7 → migratable to 7" '["migratable",7]' "$(row 810 '[.class, .target_user_id]')"
else
    eq "⭐ a roster id 7.0 → unmapped, naming the value, no target" '["unmapped",null]|true' \
       "$(row 810 '[.class, .target_user_id]')|$(has 'kanban_user_id[\"'"$KB_STUB_HOST"'\"] = 7.0, not a positive integer written as plain digits' "$(row 810 .why)")"
fi

unset -f mig_seed mig row kb_stub_route
unset MIG_CFG MIG_DIR KB_STUB_MIG_PATCH KB_STUB_MIG_RACE

# ---------------------------------------------------------------------------
echo "== move --card-start — the work-start guard (card#9556) =="
# hooks/agent-dispatch-card-start reaches the two card-start invariants through THIS flag, being
# installed standalone and unable to source the lib bin/board-card-start calls directly. Every leg
# asserts the WHOLE request sequence, because "refused" here means NOTHING was written — not a
# write that happened to land on the stage the card was already in.
_fresh_home
kb_stub_board_config dev 42 \
    'export KB_STAGE_BACKLOG=81' \
    'export KB_STAGE_PRIORITIZED=82' \
    'export KB_STAGE_HELD=83' \
    'export KB_STAGE_IN_PROGRESS=49' \
    'export KB_STAGE_IN_REVIEW=50' \
    'export KB_STAGE_SHIPPED_TO_DEV=51' \
    'export KB_STAGE_RELEASED_TO_MAIN=52' \
    'export KB_STAGE_WONT_DO=60'
# A second board that maps NO backlog/prioritized stage — the config a guard cannot be applied on.
kb_stub_board_config nobacklog 43 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_install
CS_CFG="$TMP/coordination.config.json"
jq -cn --arg h "$KB_STUB_HOST" '{project: "acme", roster: [{name: "builder", kanban_user_id: {($h): 7}}]}' > "$CS_CFG"

# KB_STUB_CARD is the `.data` the card read answers; KB_STUB_READ swaps that read for a refusal
# or for a 2xx no card can be read out of.
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/707.json*)
            case "${KB_STUB_READ:-ok}" in
                403)    printf '403\n{"message":"This action is unauthorized."}' ;;
                nocard) printf '200\n{"ok":true}' ;;
                *)      printf '200\n{"data":%s}' "${KB_STUB_CARD:-{\"id\":707\}}" ;;
            esac ;;
        "PATCH "*/tasks/707.json)
            printf '200\n'; jq -cn --argjson b "$3" '{data: ({id:707,name:"probe"} + $b)}' ;;
        *) printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
unset KB_STUB_CARD KB_STUB_READ

# cs <stage-id|card-json> [extra kbcard args…] — run the REAL bin on a card in that state.
cs() {
    local c="$1"; shift
    case "$c" in
        '{'*) KB_STUB_CARD="$c" ;;
        *)    KB_STUB_CARD="{\"id\":707,\"workflow_stage_id\":$c,\"tags\":[\"fr\"]}" ;;
    esac
    kb_stub_reset; rc=0
    out="$(env COORD_CONFIG="$CS_CFG" COORD_AGENT=builder KB_STUB_CARD="$KB_STUB_CARD" \
        "${CS_BIN:-$BIN}" move --task 707 --column in_progress --card-start "$@" 2>"$TMP/e")" || rc=$?
    err="$(cat "$TMP/e")"
}
csbodies() { kb_stub_bodies PATCH /tasks/707.json | jq -cS .; }
CSMOVE='{"workflow_stage_id":49}'

# --- a startable card: one READ, then exactly the move this verb always sent ------------------
cs 81
eq "Backlog → rc 0"                                     "0" "$rc"
eq "⭐ Backlog → the card is READ once, then moved"      "1|$CSMOVE" "$(kb_stub_count GET /tasks/707.json)|$(csbodies)"
eq "…with the move's own echo on stdout"                "true" "$(has '"workflow_stage_id": 49' "$out")"
eq "…and nothing is refused"                            "false" "$(has 'NOTHING was written' "$err")"
cs 82
eq "Prioritized → moved"                                "$CSMOVE" "$(csbodies)"
cs 81 --stamp-owner
eq "…composes with --stamp-owner: the move, then the owner claim's write" \
   "$CSMOVE"$'\n''{"assigned_user_id":7}' "$(csbodies)"

# --- ⭐ THE DEFECT ITSELF: a started or finished card is REFUSED, and nothing is written -------
for _st in 50:in_review 51:shipped_to_dev 52:released_to_main 60:wont_do; do
    cs "${_st%%:*}"
    eq "⭐ ${_st##*:} → rc 0 (a correct refusal is not a failed move)" "0" "$rc"
    eq "⭐ ${_st##*:} → NOTHING was written"                 "" "$(csbodies)"
    eq "⭐ ${_st##*:} → no move echo on stdout"              "" "$out"
    eq "⭐ ${_st##*:} → names the stage that refused it"     "true" \
       "$(has "the card is in stage ${_st%%:*} (${_st##*:}), which is neither Backlog nor Prioritized" "$err")"
done
unset _st

# ⭐ An In Progress card is ALREADY started — a follow-up dispatch, or post-checkout fired first.
# Same refusal (rc 0, nothing written), but its OWN reason: In Progress → In Progress is not a move
# backward, and saying so sent the seat looking for a regression that never happened (card#9756).
cs 49
eq "⭐ In Progress → rc 0, NOTHING written, no move echo" "0||" "$rc|$(csbodies)|$out"
eq "⭐ In Progress → says the card is already In Progress and was left where it is" "true" \
   "$(has 'kbcard: move --card-start on task 707: the card is already In Progress (stage 49 (in_progress)), so it was left where it is and NOTHING was written' "$err")"
eq "⭐ …and never that the move would take it BACKWARD" "false" "$(has 'BACKWARD' "$err")"
cs 49 --stamp-owner
eq "In Progress + --stamp-owner → rc 0, nothing written" "0|" "$rc|$(csbodies)"

# A Held card needs a work-start signal the CALLER owns, and a dispatch has none.
cs 83
eq "Held → rc 0, nothing written"                       "0|" "$rc|$(csbodies)"
eq "…and says a parked card needs a real branch creation" "true" "$(has 'the card is HELD (stage 83 (held))' "$err")"
cs 999
eq "a stage the policy does not name → nothing written" "" "$(csbodies)"

# --- the PIN: the SECOND invariant, refused whatever the stage --------------------------------
cs '{"id":707,"workflow_stage_id":81,"block_reason":"waiting on ops","tags":[]}'
eq "⭐ pinned by block_reason → rc 0, NOTHING written"   "0|" "$rc|$(csbodies)"
eq "…and names the pin"                                 "true" "$(has 'the card is PINNED' "$err")"
cs '{"id":707,"workflow_stage_id":81,"tags":["fr","no-automove"]}'
eq "⭐ pinned by a no-automove tag → NOTHING written"    "" "$(csbodies)"
cs '{"id":707,"workflow_stage_id":81,"block_reason":"x","tags":[]}' --stamp-owner
eq "a refused move is not stamped either"               "" "$(csbodies)"

# --- ⭐ a card that could not be READ is the OTHER answer: rc 1, never a policy refusal --------
for _r in 403 nocard; do
    KB_STUB_READ=$_r cs 81
    eq "read $_r → rc 1 (a failure to establish, not a policy call)" "1" "$rc"
    eq "read $_r → NOTHING written"                     "" "$(csbodies)"
done
unset KB_STUB_READ _r
cs '{"id":707,"tags":["fr"]}'
eq "a 2xx card with no stage → rc 1, nothing written"   "1|" "$rc|$(csbodies)"
eq "…and says the card was NOT confirmed startable"     "true" "$(has 'NOT confirmed startable' "$err")"

# --- ⭐ an rc outside the lib's declared set is NO ANSWER: rc 2, nothing written (card#9756) --------
# A kbcard vendored beside a _kb-board-lib.sh that predates the card-start invariants gets rc 127
# from each call. Read as an answer, that was "not pinned", then "neither Backlog nor Prioritized"
# — a policy refusal naming a stage, for every card, which never said the lib was the cause.
_csstale="$(_bin_beside_stale_lib "$TMP/stale-both" "$BIN" kb_card_pinned kb_card_start_stage_verdict)"
for _st in 81 49 51; do
    CS_BIN="$_csstale" cs "$_st"
    eq "⭐ lib without either invariant, stage $_st → rc 2 (could not rule)"  "2" "$rc"
    eq "⭐ …NOTHING written"                                                 "" "$(csbodies)"
    eq "…the card WAS read, so this is the guard refusing and not a run that never started" "1" \
       "$(kb_stub_count GET /tasks/707.json)"
    eq "⭐ …the line names the function and the rc"                         "true" \
       "$(has "kbcard: move --card-start on task 707: kb_card_pinned returned rc 127, which is not one of its answers" "$err")"
    eq "…and it is never worded as a policy refusal"                       "false|false" \
       "$(has 'BACKWARD' "$err")|$(has 'already In Progress' "$err")"
done
CS_BIN="$_csstale" cs 81 --stamp-owner
eq "⭐ …with --stamp-owner: rc 2, and no move and no owner claim"            "2|" "$rc|$(csbodies)"
_csstale="$(_bin_beside_stale_lib "$TMP/stale-verdict" "$BIN" kb_card_start_stage_verdict)"
CS_BIN="$_csstale" cs 81
eq "⭐ lib without the stage verdict only, Backlog → rc 2, NOTHING written" "2|" "$rc|$(csbodies)"
eq "⭐ …the line names that function and the rc"                         "true" \
   "$(has "kbcard: move --card-start on task 707: kb_card_start_stage_verdict returned rc 127, which is not one of its answers" "$err")"
eq "…and it is never worded as a policy refusal"                         "false" "$(has 'BACKWARD' "$err")"
unset _csstale _st

# --- refusals that cost no request at all -----------------------------------------------------
kb_stub_reset; rc=0
"$BIN" move --task 707 --column in_review --card-start >/dev/null 2>"$TMP/e" || rc=$?
eq "--card-start beside a column other than in_progress → rc 2 before any request" "2|0" "$rc|$(kb_stub_total)"
eq "…naming the conflict"                               "true" "$(has 'has no policy to apply to a move to' "$(cat "$TMP/e")")"
kb_stub_reset; rc=0
"$BIN" --board nobacklog move --task 707 --column in_progress --card-start >/dev/null 2>"$TMP/e" || rc=$?
eq "⭐ a board env mapping no backlog stage → rc 2 before any request" "2|0" "$rc|$(kb_stub_total)"
eq "…naming the column it could not resolve"            "true" \
   "$(has "column 'backlog' is not defined on this board" "$(cat "$TMP/e")")"

# ⭐ THE NEGATIVE CONTROL, and the reason the flag is OPT-IN: without it the same finished card
# still moves, unread — which is the behaviour card#9556 reported and the behaviour every
# existing caller keeps.
kb_stub_reset; rc=0
out="$(env KB_STUB_CARD='{"id":707,"workflow_stage_id":51,"tags":["fr"]}' \
    "$BIN" move --task 707 --column in_progress 2>"$TMP/e")" || rc=$?
eq "⭐ WITHOUT --card-start a Shipped card is still moved (so the flag is load-bearing)" \
   "0|$CSMOVE" "$rc|$(csbodies)"
eq "…and the card is never read at all"                 "0" "$(kb_stub_count GET /tasks/707.json)"

unset -f cs csbodies kb_stub_route
unset KB_STUB_CARD KB_STUB_READ CS_CFG CSMOVE

_summary "kbcard-move-selftest"
