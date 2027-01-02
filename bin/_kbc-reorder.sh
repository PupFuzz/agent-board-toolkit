# shellcheck shell=bash
# _kbc-reorder.sh: `kbcard reorder`, which ranks cards within one column, and `kbcard move-board`, which
# takes a card to another board. kbcard sources it from beside itself, and it uses kbcard's functions.
# Their flags, refusals and stdout are described in kbcard's header.

# --- reorder: rank cards WITHIN one column, and REPORT FROM WHAT CAME BACK ----------------
# `PUT /tasks/reorder.json` answers with the moved cards in their new order and position, plus a `meta`
# naming the untouched cards on either side of the block. The verb compares BOTH with the request: the
# id echo says that the right cards were ranked, and the two neighbours, computed from the positions
# the board wrote, say that they landed where the call asked. The status alone says neither.
# That `meta` is computed from those positions is a fact of the board's code. This repo cannot check it.
#
# Whether the cards share one stage, whether each id names an active card, and whether the anchor is in
# the block's stage are NOT checked here. They are facts about rows this call never reads, and the
# board refuses on them in its own words.

# _kbc_reorder_anchor_offline <anchor-id> <ids-csv> <as-typed> <flag>: rc 1, with the message, when the
# anchor is itself one of the cards being moved. The CALLER owns the exit status. Unlike the board's
# other refusals, this one needs no row: both values are in hand, and a malformed call must be rc 2
# (nothing sent), not the rc 1 that tells a script the server answered.
_kbc_reorder_anchor_offline() {
    case ",$2," in
        *",$1,"*)
            echo "kbcard: reorder $4 names card $1, which is also in --ids (as '$3') — a block cannot be placed relative to one of its own members, so this call states no position at all. Nothing was sent." >&2
            return 1 ;;
    esac
}

# What follows is cmd_reorder in steps. They read its locals by name and take no arguments, except
# _kbc_reorder_within; a step that sets one of them says so. A step is called with `|| return $?`,
# which turns errexit off inside it, so each command there that can fail returns its own rc.

# _kbc_reorder_check_placement: rc 2 unless the call names EXACTLY ONE placement, and a valid one.
# Each of --placement, --before-task, --after-task, --up, --down and --push says WHERE the cards land,
# so two of them name two positions and none names no position.
_kbc_reorder_check_placement() {
    local given="" n_given=0
    [[ -n "$placement" ]]  && { given="$given --placement";   n_given=$((n_given + 1)); }
    [[ -n "$before_ref" ]] && { given="$given --before-task"; n_given=$((n_given + 1)); }
    [[ -n "$after_ref" ]]  && { given="$given --after-task";  n_given=$((n_given + 1)); }
    [[ -n "$up" ]]         && { given="$given --up";          n_given=$((n_given + 1)); }
    [[ -n "$down" ]]       && { given="$given --down";        n_given=$((n_given + 1)); }
    [[ -n "$push" ]]       && { given="$given --push";        n_given=$((n_given + 1)); }
    if [[ "$n_given" -eq 0 ]]; then
        echo "kbcard: reorder requires EXACTLY ONE placement and got none — pass --placement top|bottom, --before-task <card-number> or --after-task <card-number> with --ids, or --up N, --down N or --push with --task. A rank with nothing to land against states no position at all, so nothing was sent" >&2
        return 2
    fi
    if [[ "$n_given" -gt 1 ]]; then
        echo "kbcard: reorder takes EXACTLY ONE placement and got$given — they are different ways to say where the card(s) land, and a call naming more than one states more than one position. Nothing was sent" >&2
        return 2
    fi
    if [[ -n "$placement" && "$placement" != "top" && "$placement" != "bottom" ]]; then
        echo "kbcard: reorder --placement takes top or bottom, got '$placement' — to land the block against a particular card use --before-task/--after-task <card-number>" >&2
        return 2
    fi
}

# _kbc_reorder_check_subject: rc 2 when the placement is given the other family's subject or scope.
# Sets rel_flag to the relative flag given, or leaves it empty. The anchor forms place a BLOCK (--ids).
# The relative forms move ONE card from where it is now (--task): the board's `steps` refuses more than
# one id, since a block has no single place to count from.
_kbc_reorder_check_subject() {
    [[ -n "$up" ]]   && rel_flag="--up"
    [[ -n "$down" ]] && rel_flag="--down"
    [[ -n "$push" ]] && rel_flag="--push"
    if [[ -n "$rel_flag" ]]; then
        if [[ -n "$ids_raw" ]]; then
            echo "kbcard: reorder $rel_flag moves ONE card and takes --task <card-number>, not --ids — to rank a block use --ids with --placement/--before-task/--after-task. Nothing was sent" >&2
            return 2
        fi
    else
        if [[ -n "$task_ref" ]]; then
            echo "kbcard: reorder --task goes with --up N, --down N or --push (one card, moved relative to where it is); --placement/--before-task/--after-task place a block and take --ids. Nothing was sent" >&2
            return 2
        fi
        if [[ -n "$within_tag" ]]; then
            echo "kbcard: reorder --within-tag scopes --up, --down and --push only — --placement/--before-task/--after-task do not take it. Nothing was sent" >&2
            return 2
        fi
    fi
}

# _kbc_reorder_within <tag>: the `within` scope for the request on stdout, nothing without a tag. The
# board's quoted tag token, `tags:"T"`, has no escape for a `"`, so a tag that holds one is refused.
# This is CHECKED BEFORE the no-op of --up 0 / --down 0 (_kbc_reorder_read_steps), so that a malformed
# scope is rc 2 whatever the count.
_kbc_reorder_within() {
    local within=""
    if [[ -n "$1" ]]; then
        if [[ "$1" == *'"'* ]]; then
            echo "kbcard: reorder --within-tag '$1' contains a double quote, which the board's tags:\"…\" filter cannot carry. Nothing was sent" >&2
            return 2
        fi
        within="tags:\"$1\""
    fi
    printf '%s' "$within"
}

# _kbc_reorder_read_steps: sets steps from --up / --down, negative for up. A count of 0 places sets
# it to 0 and says that nothing was sent; the caller stops there. A sign is refused: `--up -2` would
# mean "down 2". Nine digits is more than any column holds, and jq and the board hold such a number
# exactly. kb_ere_match keeps `[0-9]` to ASCII digits in every locale.
_kbc_reorder_read_steps() {
    local n_raw="${up:-$down}"
    if [[ -n "$up" || -n "$down" ]]; then
        if ! kb_ere_match "$n_raw" '^[0-9]+$'; then
            echo "kbcard: reorder $rel_flag takes a number of places (0 or more, digits only), got '$n_raw'. Nothing was sent" >&2
            return 2
        fi
        n_raw="${n_raw#"${n_raw%%[!0]*}"}"
        if [[ ${#n_raw} -gt 9 ]]; then
            # The hint names THIS direction's way to the edge: --push has no counterpart for the bottom.
            local edge_hint
            if [[ -n "$up" ]]; then
                edge_hint="to put the card first use --push"
            else
                edge_hint="to put the card last use --ids $task_ref --placement bottom — there is no --down counterpart of --push"
            fi
            echo "kbcard: reorder $rel_flag ${up:-$down} is more places than any column holds — $edge_hint; the board clamps at either edge. Nothing was sent" >&2
            return 2
        fi
        if [[ -z "$n_raw" ]]; then
            echo "kbcard: reorder: $rel_flag 0 moves card '$task_ref' by 0 places — nothing to do, so nothing was sent." >&2
            steps=0
            return 0
        fi
        if [[ -n "$up" ]]; then steps="-$n_raw"; else steps="$n_raw"; fi
    fi
}

# _kbc_reorder_read_ids: sets ids_csv from --ids. A blank member ("5,,6") is refused like any other
# that is not a card number; dropping it would land a DIFFERENT order at rc 0.
_kbc_reorder_read_ids() {
    local rest="$ids_raw" id
    while :; do
        id="$(resolve_task "${rest%%,*}")" || return 2
        case ",$ids_csv," in
            *",$id,"*)
                echo "kbcard: reorder --ids names card $id twice — the board refuses a repeated id. Nothing was sent" >&2
                return 2 ;;
        esac
        ids_csv="${ids_csv:+$ids_csv,}$id"
        [[ "$rest" == *,* ]] || break
        rest="${rest#*,}"
    done
}

# _kbc_reorder_build_body: sets body to the request, anchor to the card of --before-task /
# --after-task, and placement to top for --push. --push is sent as placement top and checked as such;
# it is its own flag because it takes ONE card (--task) and a scope.
_kbc_reorder_build_body() {
    [[ -n "$push" ]] && placement="top"
    if [[ -n "$steps" ]]; then
        body="$(jq -n --arg ids "$ids_csv" --argjson s "$steps" --arg w "$within" \
            '{ids: $ids, steps: $s} + (if $w == "" then {} else {within: $w} end)')" || return $?
    elif [[ -n "$placement" ]]; then
        body="$(jq -n --arg ids "$ids_csv" --arg p "$placement" --arg w "$within" \
            '{ids: $ids, placement: $p} + (if $w == "" then {} else {within: $w} end)')" || return $?
    elif [[ -n "$before_ref" ]]; then
        anchor="$(resolve_task "$before_ref")" || return 2
        _kbc_reorder_anchor_offline "$anchor" "$ids_csv" "$before_ref" --before-task || return 2
        body="$(jq -n --arg ids "$ids_csv" --argjson a "$anchor" '{ids: $ids, before_task_id: $a}')" || return $?
    else
        anchor="$(resolve_task "$after_ref")" || return 2
        _kbc_reorder_anchor_offline "$anchor" "$ids_csv" "$after_ref" --after-task || return 2
        body="$(jq -n --arg ids "$ids_csv" --argjson a "$anchor" '{ids: $ids, after_task_id: $a}')" || return $?
    fi
}

# Gate 1: WHICH cards came back. It does not measure the order: the board builds the returned list from
# the request's own id list, so it can only differ when something larger went wrong there.
_kbc_reorder_gate_cards() {
    local got_ids
    got_ids="$(jq -r '[.[].id] | join(",")' <<<"$ranked")" || return $?
    if [[ "$got_ids" != "$ids_csv" ]]; then
        echo "kbcard: reorder on ids $ids_csv: HARD FAILURE — the PUT answered 2xx and the cards the board returned, in the order it returned them, are '$got_ids'. The status is not the rank; the read-back is. The write DID go out, so the column may have been ranked some other way — re-read it before re-issuing." >&2
        return 1
    fi
}

# Gate 2: THE ONLY GATE THAT MEASURES THE ORDER INSIDE THE BLOCK. Gate 1 restates the request and gate 3
# rules on where the block landed AS A WHOLE. `position` is the one value in the answer that the
# request did not supply, so it is the only one that can contradict it.
#
# Numbers that do not strictly increase are a MEASUREMENT that the rank is wrong: rc 1. A row without a
# numeric position gives no order to read: rc 3. Ties count as not increasing, because nothing in the
# answer says which of the two cards comes first.
_kbc_reorder_gate_order() {
    local pos_verdict
    pos_verdict="$(jq -r '[.[].position] as $p
        | if ([$p[] | select(type != "number")] | length) > 0 then "not-numeric"
          elif $p != ($p | sort) or (($p | unique | length) != ($p | length)) then "not-ascending"
          else "ok" end' <<<"$ranked")" || return $?
    case "$pos_verdict" in
        ok) ;;
        not-numeric)
            _kbc_unverified reorder "on ids $ids_csv" "The PUT answered 2xx and at least one ranked card carries no numeric position (got $(jq -c '[.[].position]' <<<"$ranked")). Position is the only value in this response the request did not supply, so the ORDER the board wrote is UNMEASURED and what is left is this call's own id list handed back. The write DID go out — re-read the column before re-issuing." || return $? ;;
        *)
            echo "kbcard: reorder on ids $ids_csv: HARD FAILURE — the PUT answered 2xx and the positions the board wrote are not strictly increasing in the order it returned them (got $(jq -c '[.[].position]' <<<"$ranked")), so the block is NOT ranked in the order --ids asked for. The status is not the rank; the read-back is. The cards WERE ranked — just not in that order — so re-read the column before re-issuing." >&2
            return 1 ;;
    esac
}

# Gate 3: where the block landed AS A WHOLE, against the untouched cards on either side of it. Two forms
# are not ruled on here:
#   --up / --down (steps is set) name no neighbour to compare with; _kbc_reorder_gate_moved rules.
#   A SCOPED --push (within is set, steps is not) can have out-of-scope cards above it, and the board
#     sends a --push no meta.moved, so the neighbours are only REPORTED (_kbc_reorder_report).
# An UNSCOPED --push is held to the top of the column, like --placement top.
_kbc_reorder_gate_bracket() {
    local want_side="" want_val="" got_val=""
    if [[ -z "$steps" && -z "$within" ]]; then
        case "${placement:-anchor}" in
            top)    want_side="before_task_id"; want_val="null"     ;;
            bottom) want_side="after_task_id";  want_val="null"     ;;
            *)      if [[ -n "$before_ref" ]]; then want_side="after_task_id"; else want_side="before_task_id"; fi
                    want_val="$anchor" ;;
        esac
        got_val="$(jq -r --arg k "$want_side" '.[$k] // "null"' <<<"$meta")" || return $?
    fi
    if [[ -n "$want_side" && "$got_val" != "$want_val" ]]; then
        echo "kbcard: reorder on ids $ids_csv: HARD FAILURE — the PUT answered 2xx and the board reports the block landed with $want_side=$got_val, where this call asked for $want_side=$want_val. The status is not the placement; the read-back is. The cards WERE ranked — they are just not where this call asked — so re-read the column before re-issuing. The board's own meta: $meta" >&2
        return 1
    fi
}

# Gate 4: a RELATIVE move, by the `meta.moved` / `meta.clamped` the board answers a `steps` request with
# (signed like `steps`). Absent or not an integer/boolean is rc 3. A move in the wrong direction or
# past the count asked for is rc 1. A clamp is no failure: the card is at the edge of its scope, and
# the report says so.
#
# `contradiction` is about the ANSWER, not the move: the board computes `clamped = (moved != steps)`, so
# an answer where that does not hold cannot be trusted to say what the write did: rc 3. It is checked
# after `overrun`, the more specific failure.
_kbc_reorder_gate_moved() {
    [[ -n "$steps" ]] || return 0
    local rel_verdict
    rel_verdict="$(jq -r --argjson s "$steps" '
            if (.moved | type) != "number" or (.clamped | type) != "boolean" then "unread"
            elif (.moved | . != floor) then "unread"
            elif ($s < 0 and (.moved > 0 or .moved < $s)) or ($s > 0 and (.moved < 0 or .moved > $s)) then "overrun"
            elif .clamped != (.moved != $s) then "contradiction"
            else "ok" end' <<<"$meta")" || return $?
    case "$rel_verdict" in
        ok) ;;
        unread)
            _kbc_unverified reorder "on task $ids_csv" "The PUT answered 2xx and its meta carries no integer moved and boolean clamped (got $(jq -c '{moved, clamped}' <<<"$meta")), so how far the card moved is UNMEASURED." || return $? ;;
        contradiction)
            _kbc_unverified reorder "on task $ids_csv" "The PUT answered 2xx and its meta is self-contradictory: clamped=$(jq -r '.clamped' <<<"$meta") but moved=$(jq -r '.moved' <<<"$meta") against steps=$steps, and the board's own rule is clamped = (moved != steps) — this reply is one BoardPositionService::resolveRelative cannot produce, so how far the card moved is UNMEASURED." || return $? ;;
        overrun)
            echo "kbcard: reorder $rel_flag on task $ids_csv: HARD FAILURE — the PUT answered 2xx and the board reports moved=$(jq -r '.moved' <<<"$meta"), where this call asked for steps=$steps (at most that many places, in that direction). The status is not the move; the read-back is. Re-read the column before re-issuing. The board's own meta: $meta" >&2
            return 1 ;;
    esac
}

# _kbc_reorder_report: what the answer says happened, on stderr, once every gate has passed.
_kbc_reorder_report() {
    local n_moved=""
    if [[ -n "$steps" ]]; then
        local dir="down" edge="last" n_asked="$steps" scope="its column"
        [[ "$steps" == -* ]] && { dir="up"; edge="first"; n_asked="${steps#-}"; }
        n_moved="$(jq -r 'if .moved < 0 then -.moved else .moved end' <<<"$meta")"
        [[ -n "$within_tag" ]] && scope="the cards of its column tagged '$within_tag'"
        if [[ "$(jq -r '.clamped' <<<"$meta")" == "true" ]]; then
            if [[ "$n_moved" == "0" ]]; then
                echo "kbcard: reorder: $rel_flag $n_asked CLAMPED — card $ids_csv is already $edge among $scope, so it did not move and nothing was written." >&2
            else
                echo "kbcard: reorder: $rel_flag $n_asked CLAMPED — card $ids_csv moved $dir $n_moved place(s), not $n_asked, and is now $edge among $scope." >&2
            fi
        else
            echo "kbcard: reorder: card $ids_csv moved $dir $n_moved place(s) among $scope." >&2
        fi
    elif [[ -n "$within" ]]; then
        echo "kbcard: reorder: --push put card $ids_csv first among the cards of its column tagged '$within_tag'. The bracket below is reported, not compared: cards outside that tag may sit above it." >&2
    fi

    if [[ "$(jq -r '.renumbered' <<<"$meta")" == "true" ]]; then
        echo "kbcard: reorder: the board reports renumbered=true — the stage's position COORDINATES were re-spaced onto an even ladder because the gap between two neighbours was exhausted. NO card's rank changed by it — the re-spaced cards kept their order and are NOT in the list below, which is the cards THIS call ranked — and the board records it as ONE lane.cards_renumbered event rather than as N moves." >&2
    fi
    # A clamped move by 0 places wrote nothing, so it must not be announced as a reorder: the CLAMPED
    # line above has said so. stdout is the same either way.
    if [[ -n "$steps" && "$n_moved" == "0" ]]; then
        :
    else
        echo "kbcard: reorder: $(jq 'length' <<<"$ranked") card(s) ranked in stage $(jq -r '.workflow_stage_id' <<<"$meta") — read back from the board's own returned collection, landing between card $(jq -r '.before_task_id // "none"' <<<"$meta") and card $(jq -r '.after_task_id // "none"' <<<"$meta")." >&2
    fi
}

cmd_reorder() {
    local ids_raw="" placement="" before_ref="" after_ref=""
    local task_ref="" up="" down="" push="" within_tag=""
    # Set by the steps.
    local rel_flag="" within steps="" ids_csv="" body anchor="" resp ranked meta
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ids)         kb_require_value "$1" "${2:-}" || return 2; ids_raw="$2"; shift 2 ;;
            --placement)   kb_require_value "$1" "${2:-}" || return 2; placement="$2"; shift 2 ;;
            --before-task) kb_require_value "$1" "${2:-}" || return 2; before_ref="$2"; shift 2 ;;
            --after-task)  kb_require_value "$1" "${2:-}" || return 2; after_ref="$2"; shift 2 ;;
            --task)        kb_require_value "$1" "${2:-}" || return 2; task_ref="$2"; shift 2 ;;
            --up)          kb_require_value "$1" "${2:-}" || return 2; up="$2"; shift 2 ;;
            --down)        kb_require_value "$1" "${2:-}" || return 2; down="$2"; shift 2 ;;
            --within-tag)  kb_require_value "$1" "${2:-}" || return 2; within_tag="$2"; shift 2 ;;
            --push)        push=1; shift ;;
            *) _kbc_unknown_arg reorder "$1"; return 2 ;;
        esac
    done
    [[ -n "$ids_raw" || -n "$task_ref" ]] || {
        echo "kbcard: reorder requires --ids \"<card-number>[,<card-number>...]\" — the cards to rank, in the order they should end up in — or --task <card-number> with --up N / --down N / --push to move ONE card relative to where it is" >&2
        return 2
    }

    _kbc_reorder_check_placement || return $?
    _kbc_reorder_check_subject || return $?
    within="$(_kbc_reorder_within "$within_tag")" || return $?
    # The one card of a relative form, read before a zero step can answer for a call that names none.
    if [[ -n "$rel_flag" ]]; then ids_csv="$(resolve_task "$task_ref")" || return 2; fi
    _kbc_reorder_read_steps || return $?
    [[ "$steps" != 0 ]] || return 0
    if [[ -z "$rel_flag" ]]; then _kbc_reorder_read_ids || return $?; fi
    _kbc_reorder_build_body || return $?

    resp="$(_kbc_write reorder "on ids $ids_csv" "" kb_api PUT "/tasks/reorder.json" "$body")" || return $?
    # A `.data` that is not a list must reach the UNVERIFIED line, not pass for an empty list, which
    # would read as "the board ranked nothing".
    ranked="$(kb_parse_resp "$resp" -c '.data | select(type == "array") | map({id, name, workflow_stage_id, swimlane_id, position})')"
    [[ -n "$ranked" ]] || _kbc_unverified reorder "on ids $ids_csv" "The PUT answered 2xx and no ranked-card list could be read out of its body, so where those cards now sit is UNMEASURED." || return $?
    meta="$(kb_parse_resp "$resp" -c '.meta | select(type == "object")')"
    [[ -n "$meta" ]] || _kbc_unverified reorder "on ids $ids_csv" "The PUT answered 2xx with a ranked-card list and no meta block, so the ACHIEVED placement — which card the block landed between — is UNMEASURED." || return $?

    _kbc_reorder_gate_cards || return $?
    _kbc_reorder_gate_order || return $?
    _kbc_reorder_gate_bracket || return $?
    _kbc_reorder_gate_moved || return $?
    # A plain statement, not `|| return`: errexit stays on inside it.
    _kbc_reorder_report
    # printf and not jq straight to stdout: readback-before-success-census.sh recognises a verb's
    # result by an `echo` or `printf`.
    printf '%s\n' "$(jq -n --argjson meta "$meta" --argjson ranked "$ranked" '$meta + {ranked: $ranked}')"
}

# --- move-board: take a card to ANOTHER board in place, confirmed from a re-read --------------
# `POST /tasks/{task}/move-board.json` keeps the card's id, so its comments, changelog, attachments,
# subtasks, time trackers and task links survive. Creating the card again on the target and deleting
# the original would lose them.
#
# The route takes board_id, card_type_id and workflow_stage_id, each validated against the TARGET board,
# and an optional swimlane_id (null or absent = laneless); any other top-level key is a 422. Whether
# card_type_id may be omitted, as for a board that declares no card types, is the board's to decide.
# The move CLEARS `payload`, and an assignee who is not a member of the target; both are said on stderr
# BEFORE the write, from a read of the card.

# _kbc_move_board_target <to-board> <column> <card-type|""> <swimlane|"">: resolve everything the move
# sends from the TARGET board env, and print {env, token_file, body} as one JSON object. A refusal is
# rc 2 with the reason on stderr, before any request.
#
# ⛔ It must run in a SUBSHELL. stage_id, native_type_id and swimlane_id read the KB_* variables of this
# process, which are the SOURCE board's here. kb_load_config clears them before it sources the target
# env, so a key the target does not declare resolves to nothing and not to the source board's id. The
# subshell keeps the target's values out of the rest of the run.
#
# A numeric --to-board is mapped to its env first and then loaded by name, so kb_load_config is the one
# way to a board id.
_kbc_move_board_target() (
    local to="$1" column="$2" ctype="$3" lane="$4" name envf found
    if kb_is_uint "$to"; then
        envf="$(kb_board_env_for "$to")" || {
            echo "kbcard: move-board --to-board $to: no board env on this box declares KB_BOARD_ID=$to, and the target's column, card type and swimlane ids can only be resolved out of its board env — pass the board's NAME, or add its env (docs/INSTALL.md §3b). Nothing was sent." >&2
            found="$(_kb_discovered_boards)"
            [[ -z "$found" ]] || echo "kbcard:   boards found on this box: $found" >&2
            return 2
        }
        name="${envf##*/.kanban-}"; name="${name%-board.env}"
    else
        name="$to"
    fi
    # The source board's load has already reported an inherited board id.
    _KB_INHERITED_BOARD_ID=""
    # --no-token: the move is ONE request, on the SOURCE board's token, so the target's token file
    # may be absent or unreadable.
    kb_load_config "$name" --no-token || return 2
    local where="resolved against the TARGET board env $KB_BOARD_ENV"
    # These ids go into the jq filter of the read-back, so a value that is no id is refused here,
    # before the write.
    kb_is_uint "$KB_BOARD_ID" && [[ "$KB_BOARD_ID" -gt 0 ]] || {
        echo "kbcard: move-board: KB_BOARD_ID='$KB_BOARD_ID' in $KB_BOARD_ENV is not a board id. Nothing was sent." >&2
        return 2
    }
    local stage
    stage="$(stage_id "$column")" || { echo "kbcard: move-board: --column $column was $where. Nothing was sent." >&2; return 2; }
    kb_is_uint "$stage" && [[ "$stage" -gt 0 ]] || {
        echo "kbcard: move-board: --column $column maps to '$stage' in $KB_BOARD_ENV, which is not a stage id (\`000\` is the not-yet-configured placeholder). Nothing was sent." >&2
        return 2
    }
    local type_id=""
    if [[ -n "$ctype" ]]; then
        if kb_is_uint "$ctype"; then
            [[ "$ctype" -gt 0 ]] || { echo "kbcard: move-board --card-type 0 names no card type — pass a card type id of board $KB_BOARD_ID, or omit --card-type to move onto a board that declares none. Nothing was sent." >&2; return 2; }
            type_id="$ctype"
        else
            type_id="$(native_type_id "$ctype")"
            [[ -n "$type_id" ]] || {
                echo "kbcard: move-board --card-type $ctype: $(_kbc_env_var TYPE "$ctype") maps no native card type in $KB_BOARD_ENV (unset, \`000\`, or KB_TYPING_MODE=tags there) — pass a card type id of board $KB_BOARD_ID, or omit --card-type to move onto a board that declares no card types. Nothing was sent." >&2
                return 2
            }
        fi
    fi
    local lane_json="null" send_lane=""
    if [[ -n "$lane" ]]; then
        lane_json="$(_kbc_swimlane_value "$lane")" || { echo "kbcard: move-board: --swimlane $lane was $where. Nothing was sent." >&2; return 2; }
        send_lane=1
    fi
    # The token PATH goes to jq through the environment of this one call, not through argv: --no-token
    # never checks it, so it may be a pasted secret, and any user can read a process's argv
    # (/proc/<pid>/cmdline) but not its environment.
    _KBC_MB_TOK="$KB_TOKEN_FILE" jq -nc --arg env "$KB_BOARD_ENV" \
           --argjson b "$KB_BOARD_ID" --argjson s "$stage" --arg t "$type_id" \
           --argjson l "$lane_json" --arg sl "$send_lane" \
        '{env: $env, token_file: env._KBC_MB_TOK,
          body: ({board_id: $b, workflow_stage_id: $s}
                 + (if $t == "" then {} else {card_type_id: ($t | tonumber)} end)
                 + (if $sl == "" then {} else {swimlane_id: $l} end))}'
)

cmd_move_board() {
    local task_ref="" to_board="" column="" ctype="" lane="" yes="" dry="" ans=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --task) kb_require_value "$1" "${2:-}" || return 2; task_ref="$2"; shift 2 ;;
            --to-board) kb_require_value "$1" "${2:-}" || return 2; to_board="$2"; shift 2 ;;
            --column) kb_require_value "$1" "${2:-}" || return 2; column="$2"; shift 2 ;;
            --card-type) kb_require_value "$1" "${2:-}" || return 2; ctype="$2"; shift 2 ;;
            --swimlane) kb_require_value "$1" "${2:-}" || return 2; lane="$2"; shift 2 ;;
            --yes|-y) yes=1; shift ;;
            --dry-run) dry=1; shift ;;
            *) _kbc_unknown_arg move-board "$1"; return 2 ;;
        esac
    done
    [[ -z "$task_ref" || -z "$to_board" || -z "$column" ]] && { echo "kbcard: move-board requires --task, --to-board and --column" >&2; return 2; }
    # Refused before any request: this shell has nobody to answer the prompt.
    if [[ -z "$yes" && -z "$dry" && ! -t 0 ]]; then
        echo "kbcard: move-board requires --yes in a non-interactive shell — the move CLEARS the card's custom-field payload, correlation stamps included, and nothing restores it. --dry-run shows what it would clear. Nothing was sent." >&2
        return 2
    fi
    local target body to_id to_env to_tok _kbmb_x
    # Untraced: $target and $to_tok carry the target's token PATH, which --no-token never checks and
    # which may be a pasted secret. `bash -x` would print it.
    kb_xtrace_off _kbmb_x
    target="$(_kbc_move_board_target "$to_board" "$column" "$ctype" "$lane")" || { kb_xtrace_restore _kbmb_x; return 2; }
    to_tok="$(jq -r '.token_file' <<<"$target")"
    kb_xtrace_restore _kbmb_x
    body="$(jq -c '.body' <<<"$target")"
    to_id="$(jq -r '.body.board_id' <<<"$target")"
    to_env="$(jq -r '.env' <<<"$target")"
    local task
    task="$(resolve_task "$task_ref")" || return 2

    # THE READ BEFORE THE WRITE. What the move destroys depends on THIS card, so a card that cannot be
    # read is refused: otherwise the warning below would be a guess.
    # Neither assignment is traced, because each holds a whole card.
    local pre card from_id held uid
    kb_xtrace_off _kbmb_x
    pre="$(kb_card_witness "$task")" || {
        kb_xtrace_restore _kbmb_x
        echo "kbcard: move-board on task $task: the card could not be READ, so what this move would clear from it is unknown — refusing before the write. Nothing was sent." >&2
        return 1
    }
    [[ "$(jq -r '.state' <<<"$pre")" == "present" ]] || { kb_xtrace_restore _kbmb_x; echo "kbcard: move-board: the board does not know card $task (404) — nothing was sent" >&2; return 1; }
    card="$(jq -c '.card' <<<"$pre")"
    kb_xtrace_restore _kbmb_x
    from_id="$(jq -r '.board_id // "?"' <<<"$card")"
    # The values too, since the board keeps none of them. They are text from the board printed just
    # above the [y/N] prompt, where a C0 control could erase or forge this warning. So a key goes
    # through c0_header, and a string value that holds a control is printed as its JSON encoding, which
    # keeps the exact value on one `  key=value` line. A string that starts with `"` is encoded too, so
    # a leading `"` always means JSON.
    held="$(jq -r "$_KBC_C0_DEFS"'
      .payload | if . == null or . == {} then "" elif type == "object" then
        to_entries | map("  \(.key | c0_header)=\(.value | if type == "string" and (startswith("\"") | not) and (explode | all(. >= 32)) then . else tojson end)") | join("\n")
      else "  \(tojson)" end' <<<"$card")"
    uid="$(jq -r '.assigned_user_id // empty' <<<"$card")"
    # From the READ, not from --board: a task id is global, so the card may be on a third board.
    if [[ "$from_id" == "$to_id" ]]; then
        echo "kbcard: move-board: card $task is already on board $to_id — this verb moves a card to ANOTHER board; for a column on the same board, use: kbcard --board <name> move --task $task --column $column. Nothing was sent." >&2
        return 2
    fi
    echo "kbcard: move-board: card $task, board $from_id → board $to_id ($to_env): column $column (stage $(jq -r '.workflow_stage_id' <<<"$body")), card type $(jq -r '.card_type_id // "none (--card-type omitted)"' <<<"$body"), swimlane $(jq -r 'if has("swimlane_id") and .swimlane_id != null then .swimlane_id else "none (laneless)" end' <<<"$body")" >&2
    if [[ -n "$held" ]]; then
        printf '%s\n%s\n%s\n' "kbcard: move-board: ⚠ the move CLEARS the card's custom-field payload, which holds:" "$held" \
            "kbcard: move-board: none of it is carried to board $to_id and nothing restores it — a correlation stamp (dl_number, pr_number, pr_url, …) among it stops correlating this card" >&2
    else
        echo "kbcard: move-board: the card's custom-field payload is empty, so the move's payload clear loses nothing" >&2
    fi
    [[ -z "$uid" ]] || echo "kbcard: move-board: ⚠ the card is assigned to $(_kbc_user_render "$uid"); the board keeps an assignee only when that user is a member of board $to_id, which is not readable from here — so the assignment MAY be cleared" >&2
    echo "kbcard: move-board: kept: the card's id, name, description, tags, comments, changelog, attachments, subtasks, time trackers and task links" >&2

    if [[ -n "$dry" ]]; then
        printf '  POST /tasks/%s/move-board.json  %s\n' "$task" "$body"
        return 0
    fi
    if [[ -z "$yes" ]]; then
        # `|| ans=""` so an EOF at the prompt takes the abort path rather than set -e's.
        read -r -p "Move card $task to board $to_id, clearing its custom-field payload? [y/N] " ans || ans=""
        [[ "$ans" == [yY] ]] || { echo "kbcard: aborted — card $task left on board $from_id, nothing written" >&2; return 0; }
    fi

    local prc=0 lead="the POST answered 2xx"
    _kbc_send kb_stage_write POST "/tasks/$task/move-board.json" "$body" >/dev/null || prc=$?
    if [[ "$prc" -eq "$KBC_RC_UNVERIFIED" ]]; then
        # The board may have moved the card before the answer was lost; the re-read below tells.
        lead="the POST $KBC_WRITE_FAULT"
    elif [[ "$prc" -ne 0 ]]; then
        local tokn _kbmb_y
        kb_xtrace_off _kbmb_y
        tokn="the token this run resolved for its own board ($(kb_path_shown "$KB_TOKEN_FILE"))"
        [[ -z "$to_tok" || "$to_tok" == "$KB_TOKEN_FILE" ]] || tokn="$tokn — NOT the one board $to_id's env declares ($(kb_path_shown "$to_tok")): the move is ONE request and carries ONE token"
        kb_xtrace_restore _kbmb_y
        case "${KB_HTTP:-}" in
            401) echo "kbcard: move-board on task $task: HTTP 401 — the token was not accepted — invalid or expired. The request carried $tokn. Nothing was moved." >&2 ;;
            403) echo "kbcard: move-board on task $task: HTTP 403 is a POLICY refusal, not a card problem. A cross-board move needs the token to UPDATE card $task on board $from_id AND to CREATE cards on board $to_id, and one of the two is missing. The request carried $tokn. Nothing was moved." >&2 ;;
        esac
        return 1
    fi

    # THE OUTCOME IS THE RE-READ, NOT THE STATUS. Every id this call sent is compared. card_type_id is
    # null when --card-type was omitted: the board accepts that only on a board without card types.
    # swimlane_id is null when none was sent: the card then lands laneless. All four are validated
    # integers or null, so they cannot break the jq filter.
    local pred w crc=0 exp
    exp="$(jq -c '{board_id, workflow_stage_id, card_type_id: (.card_type_id // null), swimlane_id: (.swimlane_id // null)}' <<<"$body")"
    pred=".state == \"present\" and (.card | {board_id, workflow_stage_id, card_type_id, swimlane_id}) == $exp"
    kb_xtrace_off _kbmb_x; w="$(kb_confirm_card "$task" "$pred")" || crc=$?; kb_xtrace_restore _kbmb_x
    if [[ "$crc" -eq "$KBC_RC_UNVERIFIED" ]]; then
        _kbc_unverified move-board "on task $task" "After the write ($lead), card $task could not be re-read, so whether it now reads on board $to_id is UNKNOWN. Re-read it (kbcard show --task $task) before re-issuing." || return $?
    fi
    if [[ "$crc" -ne 0 ]]; then
        local got
        got="$(jq -c '.card | {board_id, workflow_stage_id, card_type_id, swimlane_id}' <<<"$w")"
        if [[ "$(jq -r '.state' <<<"$w")" != "present" ]]; then
            echo "kbcard: move-board on task $task: HARD FAILURE — $lead and card $task does not re-read at all (404 on a ?trashed=1 read). The status is not the move; the read-back is." >&2
        elif [[ "$(jq -r '.board_id' <<<"$got")" != "$to_id" ]]; then
            echo "kbcard: move-board on task $task: HARD FAILURE — $lead and card $task still re-reads on board $(jq -r '.board_id' <<<"$got"), not board $to_id: it did not move. The status is not the move; the read-back is." >&2
        else
            echo "kbcard: move-board on task $task: HARD FAILURE — $lead and card $task moved partially: it DID move to board $to_id, but re-reads as $got where this call sent $exp. It is on the target board and not where it was asked — re-read it before acting." >&2
        fi
        return 1
    fi
    [[ "$prc" -eq 0 ]] || echo "kbcard: move-board: $lead, and the re-read shows the move landed anyway" >&2
    local out
    out="$(jq '.card | {id, name, board_id, workflow_stage_id, card_type_id, swimlane_id, assigned_user_id, payload}' <<<"$w")"
    echo "kbcard: move-board: card $task moved from board $from_id to board $to_id — re-read after the POST: $(jq -c '{board_id, workflow_stage_id, card_type_id, swimlane_id}' <<<"$out")" >&2
    local post_uid
    post_uid="$(jq -r '.assigned_user_id // empty' <<<"$out")"
    if [[ -n "$uid" && "$post_uid" != "$uid" ]]; then
        echo "kbcard: move-board: the board cleared the card's assignment ($(_kbc_user_render "$uid")) — that user is not a member of board $to_id" >&2
    fi
    printf '%s\n' "$out"
}
