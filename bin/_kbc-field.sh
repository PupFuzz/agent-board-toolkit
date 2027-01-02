# shellcheck shell=bash
# _kbc-field.sh: `kbcard field`, the custom fields of a board: list, create, delete, retype, set-options.
# kbcard sources it from beside itself, and it uses kbcard's functions. Its help is in kbcard's header.
#
# Custom fields are defined per board, and a task write with an unknown payload key is a 422. The board
# index is the ONLY read surface: /custom_fields/<id>.json takes PATCH and DELETE but no GET. So EVERY
# sub-verb reads the whole board's field set and selects by id or key.
#
#   GET    /boards/<id>/custom_fields.json        any board member
#   POST   /boards/<id>/custom_fields.json        needs custom_field.manage (admin)
#   PATCH  /custom_fields/<id>.json               the key is IMMUTABLE; a type change is a 422 that
#                                                 points at the next route
#   POST   /custom_fields/<id>/change-type.json   the ATOMIC conversion
#   DELETE /custom_fields/<id>.json               204, empty body
#
# WHY `delete` REFUSES a field that cards carry, and why `retype` does not delete and create:
#   * Deleting a definition leaves the values in tasks.payload, and they are NEVER checked again. A new
#     field with the same key finds them in their old JSON type.
#   * Deleting PURGES the search index for the key, and creating does NOT rebuild it; only a payload
#     WRITE of the key does.
# So after delete and create every search filter on the key matches no card. The conversion route changes
# the definition and all values in ONE transaction and rebuilds the index.
# ⚠ Both effects reach EVERY card of the board, while the refusal counts only live, non-archived cards
# (_kbc_field_census_population_note).

# _KBC_FIELD_TYPES: the types the server knows, in its order. Any other is refused before a request.
_KBC_FIELD_TYPES=(string number date enum multi_select boolean url)

# _kbc_field_type_takes_options <type>: rc 0 for the two types whose `options` the server interprets. On
# any other type it STORES the array and never reads it, so the verbs refuse options there.
_kbc_field_type_takes_options() { [[ "$1" == "enum" || "$1" == "multi_select" ]]; }

_kbc_field_require_type() {
    local t
    for t in "${_KBC_FIELD_TYPES[@]}"; do [[ "$1" == "$t" ]] && return 0; done
    echo "kbcard: '$1' is not a custom-field type (expected one of: ${_KBC_FIELD_TYPES[*]})" >&2
    return 2
}

# _KBC_FIELD_JQ: the ONE reading of a custom field's `options` column, as jq defs that every option reader
# puts in front of its filter. What the column can hold follows from the server's write rules:
#   * enum / multi_select: entries are {value: string, label?: string} objects, or LEGACY bare strings,
#     which the server still reads as values. The column can also be a JSON object whose VALUES are the
#     entries; jq's `.[]` and `map` read both forms. kbc_opt_unreadable names any other entry, so that
#     the caller refuses instead of guessing.
#   * every other type: the server never reads the array, so kbc_opts is the column as it is.
# kbc_field_row is what `field list`, set-options and retype print.
_KBC_FIELD_JQ='
def kbc_takes_options: .type == "enum" or .type == "multi_select";
def kbc_opt_readable:
    type == "string"
    or (type == "object" and (.value | type) == "string" and ((.label | type) as $t | $t == "null" or $t == "string"));
def kbc_opt_unreadable:
    if (kbc_takes_options | not) or .options == null then []
    elif (.options | type) == "array" or (.options | type) == "object" then [.options[] | select(kbc_opt_readable | not)]
    else [.options] end;
def kbc_opts:
    if (kbc_takes_options | not) or .options == null then .options
    elif kbc_opt_unreadable != [] then error("kbcard: custom field \(.key) has option entries kbcard cannot read: \(kbc_opt_unreadable | tojson)")
    else .options | map(if type == "string" then {value: ., label: .} else {value, label: (.label // .value)} end) end;
def kbc_opt_values: [(kbc_opts // [])[] | .value];
def kbc_field_row: {id, key, label, type, options: kbc_opts};
'

# _kbc_field_opts_check <fields-json-array>: rc 1 when an enum / multi_select field in the array has an
# unreadable option set, with each bad field, its entries and the repair on stderr. The caller says what
# it did not do.
_kbc_field_opts_check() {
    local bad
    bad="$(jq -r "$_KBC_FIELD_JQ"'.[] | select(kbc_opt_unreadable != [])
        | "kbcard:   \(.key) (id \(.id), type \(.type)): \(kbc_opt_unreadable | map(tojson) | join(", ")) — to repair: kbcard field set-options --field \(.key) --options a,b,…"' <<<"$1")" || return 1
    [[ -z "$bad" ]] && return 0
    echo "kbcard: board $KB_BOARD_ID: an enum / multi_select field carries option entries kbcard cannot read (an option is a string, or an object with a string \"value\" and an optional string \"label\"):" >&2
    printf '%s\n' "$bad" >&2
    return 1
}

# _kbc_fetch_fields: the board's custom fields as a JSON array, also for the --component / --risk check.
# A 2xx without a readable field set is rc 1 like a failed read: callers would otherwise report a board
# without fields, or a field that is not defined.
_kbc_fetch_fields() {
    local resp fields
    resp="$(kb_api GET "/boards/$KB_BOARD_ID/custom_fields.json")" || return 1
    fields="$(kb_parse_resp "$resp" '.data')"
    [[ -n "$fields" ]] || {
        echo "kbcard: field read on board $KB_BOARD_ID: the read returned success but no custom-field set could be read out of its body — nothing was read (this is NOT a board with no custom fields)" >&2
        return 1
    }
    printf '%s\n' "$fields"
}

# _kbc_field_enumerate <fields-json>: the board's fields on stderr, so that an unresolved --field shows
# the real names.
_kbc_field_enumerate() {
    local defined
    defined="$(jq -r 'sort_by(.id) | map("\(.id)=\(.key) [\(.type)]") | join(", ")' <<<"$1")"
    if [[ -n "$defined" ]]; then
        echo "kbcard:   defined fields: $defined" >&2
    else
        echo "kbcard:   this board defines no custom fields" >&2
    fi
}

_kbc_field_list() {
    [[ $# -gt 0 ]] && { echo "kbcard: field list takes no arguments (select the board with the global --board flag)" >&2; return 2; }
    local fields
    fields="$(_kbc_fetch_fields)" || return 1
    _kbc_field_opts_check "$fields" || { echo "kbcard: field list: nothing was listed" >&2; return 1; }
    jq "$_KBC_FIELD_JQ"'map(kbc_field_row)' <<<"$fields"
}

# _kbc_field_resolve <name|id> <fields-json>: the field a --field reference names, by numeric id OR key.
# Prints the field object; on no match prints the message and the board's fields, and returns 2.
_kbc_field_resolve() {
    local ref="$1" fields="$2" fld
    if kb_is_uint "$ref"; then
        fld="$(jq -c --argjson id "$ref" 'map(select(.id == $id)) | .[0] // empty' <<<"$fields")"
    else
        fld="$(jq -c --arg k "$ref" 'map(select(.key == $k)) | .[0] // empty' <<<"$fields")"
    fi
    if [[ -z "$fld" ]]; then
        echo "kbcard: custom field '$ref' is not defined on board $KB_BOARD_ID" >&2
        _kbc_field_enumerate "$fields"
        return 2
    fi
    printf '%s' "$fld"
}

# _kbc_field_option_values <csv>: an --options list as a JSON array of strings, each trimmed. <csv> is
# never empty, because every caller takes it through kb_require_value. An empty value is refused by the
# server's own rule. Two refusals are THIS TOOL'S:
#   * a line break: jq -R reads line by line, so a list with an LF would become several JSON documents,
#     and a CR would be stored in a value.
#   * a duplicate value: a set's members must be distinct.
# `retype` passes its --options through to the server otherwise, so the usage header and README name these
# two as exceptions there. Dropping them would change what the verb accepts.
_kbc_field_option_values() {
    local options="$1" desired n_total n_empty n_uniq
    [[ "$options" == *[$'\n\r']* ]] && { echo "kbcard: --options contains a line break; give all the values on one line, separated by commas (a,b,c). This is kbcard's own rule, not the server's" >&2; return 2; }
    desired="$(jq -Rc 'split(",") | map(gsub("^\\s+|\\s+$";""))' <<<"$options")"
    n_total="$(jq 'length' <<<"$desired")"
    n_empty="$(jq '[.[] | select(. == "")] | length' <<<"$desired")"
    n_uniq="$(jq 'unique | length' <<<"$desired")"
    [[ "$n_empty" -gt 0 ]] && { echo "kbcard: --options has an empty value (check for a stray/leading/trailing comma)" >&2; return 2; }
    # The message says whose rule it is, so that nobody looks for it in the server.
    [[ "$n_total" -ne "$n_uniq" ]] && { echo "kbcard: --options has duplicate values; a set must be distinct. This is kbcard's own rule, not the server's — the API has no uniqueness rule on an option set" >&2; return 2; }
    printf '%s' "$desired"
}

# _kbc_field_set_options: make the option set of an enum / multi_select field EXACTLY the given list
# (members AND order), so a second identical call changes nothing. Only the ordered VALUES are compared:
# a value that is written gets label = value, the server's default.
_kbc_field_set_options() {
    local field="" options="" have_options=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --field)   kb_require_value "$1" "${2:-}" || return 2; field="$2"; shift 2 ;;
            --options) kb_require_value "$1" "${2:-}" || return 2; options="$2"; have_options=1; shift 2 ;;
            *) _kbc_unknown_arg "field set-options" "$1"; return 2 ;;
        esac
    done
    [[ -z "$field" ]]        && { echo "kbcard: field set-options requires --field <name|id>" >&2; return 2; }
    [[ -z "$have_options" ]] && { echo "kbcard: field set-options requires --options <a,b,c> (converge-to-set; at least one value)" >&2; return 2; }

    local desired
    desired="$(_kbc_field_option_values "$options")" || return 2

    # `|| return 1` and not errexit, which is off when this function runs in an `||` or `if`: an
    # empty read would then be reported as "field not defined". _kbc_fetch_fields has printed the cause.
    local fields fld
    fields="$(_kbc_fetch_fields)" || return 1
    fld="$(_kbc_field_resolve "$field" "$fields")" || return 2

    local fid ftype fkey
    fid="$(jq -r '.id' <<<"$fld")"
    ftype="$(jq -r '.type' <<<"$fld")"
    fkey="$(jq -r '.key' <<<"$fld")"

    if ! _kbc_field_type_takes_options "$ftype"; then
        echo "kbcard: field '$fkey' is type '$ftype'; set-options applies only to enum / multi_select fields" >&2
        return 2
    fi

    # An unreadable current set is NOT refused: replacing it is the repair _kbc_field_opts_check
    # names. It only rules out the no-op compare.
    local current="" current_shown="unreadable"
    if _kbc_field_opts_check "[$fld]"; then
        current="$(jq -c "$_KBC_FIELD_JQ"'kbc_opt_values' <<<"$fld")"
        current_shown="$(jq -r "$KB_JQ_C0_DEFS"'join(", ") | c0_header' <<<"$current")"
    else
        echo "kbcard: field set-options '$fkey': converging it to [$(jq -r 'join(", ")' <<<"$desired")] replaces the whole set, unreadable entries included" >&2
    fi
    if [[ "$current" == "$desired" ]]; then
        echo "kbcard: field '$fkey' options already match [$(jq -r 'join(", ")' <<<"$desired")] — no change" >&2
        jq "$_KBC_FIELD_JQ"'kbc_field_row' <<<"$fld"
        return 0
    fi

    local body result
    body="$(jq -nc --argjson vals "$desired" '{options: ($vals | map({value: .}))}')"
    result="$(_kbc_write "field set-options" "'$fkey'" "" kb_api PATCH "/custom_fields/$fid.json" "$body")" || return $?
    local row
    row="$(kb_parse_resp "$result" "$_KBC_FIELD_JQ .data | kbc_field_row")"
    [[ -n "$row" ]] || _kbc_unverified "field set-options" "'$fkey'" "The reconcile PATCH answered 2xx; which option set the board now holds is UNKNOWN." || return $?

    # READ BACK off the board index: the PATCH's own answer does not prove what the board holds.
    local after fld2 now
    after="$(_kbc_fetch_fields)" || {
        _kbc_unverified "field set-options" "'$fkey'" "The reconcile PATCH answered 2xx and the board's field set could not be re-read, so the converged option set is UNMEASURED."
        return $?
    }
    fld2="$(jq -c --argjson id "$fid" 'first(.[]? | select(.id == $id)) // empty' <<<"$after")"
    if [[ -z "$fld2" ]]; then
        echo "kbcard: field set-options '$fkey': HARD FAILURE — the reconcile answered 2xx and field id $fid is no longer defined on board $KB_BOARD_ID at all. The status is not the reconcile; the read-back is." >&2
        return 1
    fi
    now="$(jq -c "$_KBC_FIELD_JQ"'kbc_opt_values' <<<"$fld2")"
    if [[ "$now" != "$desired" ]]; then
        echo "kbcard: field set-options '$fkey': HARD FAILURE — the reconcile answered 2xx and the board now holds $now, not the $desired this call converged to (membership AND order are the target). The status is not the reconcile; the read-back is." >&2
        return 1
    fi
    echo "kbcard: field '$fkey' options reconciled: [$current_shown] -> [$(jq -r 'join(", ")' <<<"$desired")] — re-read off the board's field index and equal" >&2
    printf '%s\n' "$row"
}

# _kbc_field_create_call <key> <label> <type> <options-json|"">: POST the definition and print the ID of
# the created field. `options` is the server's OWN shape, an array of `{value, label?}` objects, and is
# sent as it is: reducing it to values here would silently drop a label.
_kbc_field_create_call() {
    local key="$1" label="$2" type="$3" opts="${4:-}"
    local body resp fid
    if [[ -n "$opts" ]]; then
        body="$(jq -nc --arg k "$key" --arg l "$label" --arg t "$type" --argjson o "$opts" \
            '{key: $k, label: $l, type: $t, options: $o}')"
    else
        body="$(jq -nc --arg k "$key" --arg l "$label" --arg t "$type" '{key: $k, label: $l, type: $t}')"
    fi
    resp="$(_kbc_write "field create" "'$key'" "If it was saved, 'field list' shows it." \
        kb_api POST "/boards/$KB_BOARD_ID/custom_fields.json" "$body")" || return $?
    # A 2xx whose body is not JSON at all (a proxy's HTML, a cut-off read) ends below too.
    fid="$(kb_parse_resp "$resp" -r '.data.id // empty')"
    [[ -n "$fid" ]] || _kbc_unverified "field create" "'$key'" "The 201 echoes the whole definition, id first, so a success carrying no id confirms nothing." || return $?

    # Read the DEFINITION back off the board index: the id is only the POST's own answer.
    local after
    after="$(_kbc_fetch_fields)" || {
        _kbc_unverified "field create" "'$key'" "The POST echoed field id $fid and the board's field set could not be re-read, so the definition's presence is UNMEASURED (treat it as LANDED: the server reported success)."
        return $?
    }
    jq -e --arg id "$fid" 'any(.[]?; (.id|tostring) == $id)' <<<"$after" >/dev/null 2>&1 || {
        echo "kbcard: field create '$key': HARD FAILURE — the POST answered success with field id $fid and board $KB_BOARD_ID does not define it on a re-read. The status is not the definition; the read-back is." >&2
        return 1
    }
    printf '%s' "$fid"
}

# _kbc_field_delete_call <id> <key>: DELETE the definition and VERIFY on the board index that it is gone;
# the 204 has no body to check. THE RC IS THE BOARD'S STATE:
#   1: the DELETE was refused. The board is INTACT.
#   3: nobody read the board: the DELETE's own answer was lost (_kbc_send), or it was a 2xx and the re-read
#      failed. After a 2xx, assume it LANDED. Never report this as "nothing happened".
#   4: the DELETE returned 2xx and the field is STILL defined. The board is intact.
_kbc_field_delete_call() {
    local fid="$1" fkey="$2" fields
    _kbc_write "field delete" "'$fkey'" "'field list' shows whether it is still defined." \
        kb_api DELETE "/custom_fields/$fid.json" >/dev/null || return $?
    fields="$(_kbc_fetch_fields)" || {
        echo "kbcard: field '$fkey' DELETE returned success but the board's field set could not be re-read — the delete is UNVERIFIED (treat it as LANDED: the server reported success)" >&2
        return 3
    }
    if jq -e --argjson id "$fid" 'any(.[]?; .id == $id)' <<<"$fields" >/dev/null 2>&1; then
        echo "kbcard: field '$fkey' (id $fid) is STILL defined on board $KB_BOARD_ID after a successful DELETE — the delete is UNVERIFIED" >&2
        return 4
    fi
    return 0
}

# _kbc_field_census_population_note <key>: WHICH cards a count of the carriers of a key can see, for every
# line that reports one. It holds on every run and every board, so it is stated unconditionally.
_kbc_field_census_population_note() {
    printf '%s' "The census reads LIVE, NON-ARCHIVED cards only (GET /tasks/search.json applies the soft-delete scope and archived_at IS NULL), so an archived or trashed card carrying '$1' is in neither the numerator nor the denominator"
}

# _kbc_field_populated <key>: the cards that CARRY the payload key, as `[{task_id, value}]` on stdout, and
# the count ALWAYS on stderr. An incomplete board read is refused: it would count too few of the cards a
# delete orphans. Even a COMPLETE read returns no archived and no trashed card, so "0 of M" never says
# that the key is unused; that is why the scope note is on the count's own line.
_kbc_field_populated() {
    local key="$1" cards rows n m
    cards="$(_kbc_board_cards "board $KB_BOARD_ID" " — refusing to act on a truncated denominator")" || return 1
    # `<<<`, never --argjson: a whole board in argv can be too large for one argument, and then jq does
    # not start.
    rows="$(jq -c --arg k "$key" \
        '[ .[] | select((.payload // {}) | has($k)) | select(.payload[$k] != null)
           | {task_id: .id, value: .payload[$k]} ]' <<<"$cards")" || {
        echo "kbcard: board $KB_BOARD_ID read could not be projected for key '$key'" >&2
        return 1
    }
    n="$(jq 'length' <<<"$rows")"
    m="$(jq '(. // []) | length' <<<"$cards")"
    echo "kbcard: $n of $m board cards carry $key — ⚠ SCOPE: $(_kbc_field_census_population_note "$key"). A zero numerator is therefore not evidence that the key is unused, and an N is a FLOOR: whatever is gated on this count — a refusal, a compare — is blind to exactly the carriers this read cannot return." >&2
    printf '%s' "$rows"
}

_kbc_field_create() {
    local key="" label="" type="" options="" have_options=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --key)     kb_require_value "$1" "${2:-}" || return 2; key="$2"; shift 2 ;;
            --label)   kb_require_value "$1" "${2:-}" || return 2; label="$2"; shift 2 ;;
            --type)    kb_require_value "$1" "${2:-}" || return 2; type="$2"; shift 2 ;;
            --options) kb_require_value "$1" "${2:-}" || return 2; options="$2"; have_options=1; shift 2 ;;
            *) _kbc_unknown_arg "field create" "$1"; return 2 ;;
        esac
    done
    [[ -z "$key" ]]   && { echo "kbcard: field create requires --key <k>" >&2; return 2; }
    [[ -z "$label" ]] && { echo "kbcard: field create requires --label <l>" >&2; return 2; }
    [[ -z "$type" ]]  && { echo "kbcard: field create requires --type <${_KBC_FIELD_TYPES[*]}>" >&2; return 2; }
    _kbc_field_require_type "$type" || return 2

    local opts=""
    if [[ -n "$have_options" ]]; then
        _kbc_field_type_takes_options "$type" || {
            echo "kbcard: --options applies only to enum / multi_select fields; on type '$type' the server stores the array and never interprets it" >&2
            return 2
        }
        opts="$(_kbc_field_option_values "$options")" || return 2
        # Without labels: the server then sets each label to its value.
        opts="$(jq -c 'map({value: .})' <<<"$opts")"
    elif _kbc_field_type_takes_options "$type"; then
        echo "kbcard: type '$type' requires --options <a,b,c> (the server rejects an enum / multi_select carrying no options)" >&2
        return 2
    fi

    # A key is UNIQUE PER BOARD, so creating it again is a 422, not a change of type.
    local fields
    fields="$(_kbc_fetch_fields)" || return 1
    if jq -e --arg k "$key" 'any(.[]?; .key == $k)' <<<"$fields" >/dev/null 2>&1; then
        echo "kbcard: board $KB_BOARD_ID already defines a custom field with key '$key' — a key is unique per board, so this is not a re-type; use 'field retype --field $key --to <type>', which converts the type in place (or 'field delete' first)" >&2
        _kbc_field_enumerate "$fields"
        return 2
    fi

    # Pass the rc on: 3 is a write that WAS SENT and not confirmed, which must not become a failure.
    local fid
    local crc=0
    fid="$(_kbc_field_create_call "$key" "$label" "$type" "$opts")" || crc=$?
    [[ "$crc" -eq 0 ]] || return "$crc"
    echo "kbcard: field '$key' created on board $KB_BOARD_ID as type '$type' (id $fid)" >&2
    printf '%s\n' "$fid"
}

_kbc_field_delete() {
    local field="" orphan=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --field)         kb_require_value "$1" "${2:-}" || return 2; field="$2"; shift 2 ;;
            --orphan-values) orphan=1; shift ;;
            *) _kbc_unknown_arg "field delete" "$1"; return 2 ;;
        esac
    done
    [[ -z "$field" ]] && { echo "kbcard: field delete requires --field <name|id>" >&2; return 2; }

    local fields fld fid fkey
    fields="$(_kbc_fetch_fields)" || return 1
    fld="$(_kbc_field_resolve "$field" "$fields")" || return 2
    fid="$(jq -r '.id' <<<"$fld")"
    fkey="$(jq -r '.key' <<<"$fld")"

    local rows n
    rows="$(_kbc_field_populated "$fkey")" || return 1
    n="$(jq 'length' <<<"$rows")"

    if [[ "$n" -gt 0 && -z "$orphan" ]]; then
        echo "kbcard: refusing to delete field '$fkey' — $n board card(s) still carry it." >&2
        echo "kbcard:   (A) the definition's deletion does NOT touch tasks.payload: those $n values survive, keep their current JSON type, and are never revalidated." >&2
        echo "kbcard:   (B) the deletion PURGES the search index for '$fkey' and a later create does NOT rebuild it — DSL filters on '$fkey' then match ZERO cards until each card's key is rewritten." >&2
        echo "kbcard:   To CHANGE THE TYPE, run 'kbcard --board <board> field retype --field $fkey --to <type>' — it calls the server's ATOMIC conversion, which deletes nothing, so neither (A) nor (B) is on its path at all." >&2
        echo "kbcard:   To delete anyway and accept both, pass --orphan-values." >&2
        return 2
    fi
    if [[ "$n" -gt 0 ]]; then
        echo "kbcard: ⚠ --orphan-values: deleting '$fkey' ORPHANS $n card value(s) — they stay in tasks.payload, undefined and never revalidated — and PURGES the search index for '$fkey', so DSL filters on that key will match ZERO cards until each card's key is rewritten." >&2
    fi

    # rc 1 (refused) and rc 4 (still defined after a 2xx) are both KNOWN failures; rc 3 is unconfirmed.
    local drc=0
    _kbc_field_delete_call "$fid" "$fkey" || drc=$?
    [[ "$drc" -eq 3 ]] && return "$KBC_RC_UNVERIFIED"
    [[ "$drc" -eq 0 ]] || return 1
    echo "kbcard: field '$fkey' (id $fid) deleted from board $KB_BOARD_ID" >&2
}

# --- field retype: the server's atomic conversion deletes nothing, so the field's other settings survive
# (`placeholder`, `is_filterable`, `position`, …). This verb repeats none of the server's rules.
#
# _kbc_field_change_type_call <http-var> <body-var> <field-id> <body>: the ONE POST to the conversion route,
# answering in the caller's two variables as kb_api_status_var does; the rc is _kbc_send's. kb_api would
# not do: it makes every failure rc 1 and sends the error body to stderr, while the ref-impact handshake
# must READ a 422's body and the statuses mean different things: 412 the type changed under us, 413 over
# one of the server's resource limits, 422 refused, 404 the definition is gone. None but 200 wrote anything.
_kbc_field_change_type_call() {
    _kbc_send kb_api_status_var "$1" "$2" POST "/custom_fields/$3/change-type.json" "$4"
}

# _kbc_field_conversion_rerun_note <have-options> <restamp-dl> <landed-known> <from> <to>: the sentence that
# says what to run again after a conversion whose outcome this run could not read.
# The server answers a request that changes no type as a no-op, but refuses it with a 422 when it carries
# options, as an options edit for the PATCH route. So once the conversion has landed, the SAME command with
# --options is refused; without them it is safe to repeat. After a 2xx (<landed-known>) the advice is to
# drop them; without an answer, to read the definition FIRST and act on the type it has.
_kbc_field_conversion_rerun_note() {
    local note
    if [[ -n "$1" && -z "$3" ]]; then
        note="Re-read the definition FIRST ('field list'), because what to re-run depends on which way the write went: if it now reads '$5', the conversion LANDED, so re-run it WITHOUT --options — the server reads options on a request that changes no type as an OPTIONS EDIT and refuses it (422, sending it to the PATCH route, which is where an option-set change belongs); if it still reads '$4', it did NOT land, so re-run this exact command — the conversion has yet to happen and its options ride with it."
    elif [[ -n "$1" ]]; then
        note="Re-run it WITHOUT --options: a conversion that already landed answers as a server-side no-op, but only on a request carrying no options — the server reads options on a request that does not change the type as an OPTIONS EDIT and refuses it (422, sending it to the PATCH route), so this exact command re-run unchanged answers that refusal instead of resolving anything, and an option-set change goes through that route."
    else
        note="Re-run this exact command: a conversion that already landed answers as a server-side no-op, so re-running is safe."
    fi
    [[ -n "$2" ]] && note="$note That re-run RUNS the --restamp-dl pass this run skipped. Whether that pass FINISHES is its own outcome, which it reports — a stored value that is not a DL number is canonicalized by no run of it."
    printf '%s' "$note"
}

# _kbc_field_change_type_report <field-id> <http> <body> <key> <from> <to> <have-options>: one outcome that
# is not a 2xx, in this tool's words AND the server's own. <have-options> is for _kbc_field_conversion_rerun_note.
# The status line, the token-masked body and the log line are what kb_api writes for a failed request;
# kb_api_status_var is silent. The body names every offending card and is the only report of what blocks
# the conversion.
_kbc_field_change_type_report() {
    local fid="$1" http="$2" resp="$3" fkey="$4" from="$5" to="$6" have_options="$7"
    local path="/custom_fields/$fid/change-type.json" resp_shown
    local _kbx; kb_xtrace_off _kbx; kb_mask_token resp_shown "${KB_TOKEN:-}" "$resp"; kb_xtrace_restore _kbx
    echo "kbcard: HTTP $http on POST $path (field '$fkey': $from -> $to)" >&2
    echo "$resp_shown" >&2
    [[ -n "${KB_LOG_FILE:-}" ]] && echo "$(date -u +%FT%TZ) POST $path HTTP-$http $resp_shown" >> "$KB_LOG_FILE"
    # Empty unless the body is a JSON OBJECT, because the lines below index it.
    local readable; readable="$(kb_parse_resp "$resp" -r 'select(type == "object") | type')"
    case "$http" in
        412) echo "kbcard: the field's type CHANGED UNDER YOU — the board says '$(kb_parse_resp "$resp" -r '.actual // empty')' where this call was sent against '$(kb_parse_resp "$resp" -r '.expected // empty')'. NOTHING was written. Re-read the definition ('field list') and re-run: the conversion you asked for may no longer be the one you want." >&2 ;;
        # The server has TWO limits that answer 413, the BOARD's cards and the cards that hold a value for THIS
        # field. Its message, printed above, says which and names the command to run instead.
        413) echo "kbcard: the conversion is over one of the server's RESOURCE rails for a type change — NOTHING was written. A rail bounds what one request may hold locks over; it is not a refusal of the conversion, and the server's message above names WHICH rail and the operator-supervised command to run instead." >&2 ;;
        404) echo "kbcard: custom field id $fid is GONE — it was deleted since this run read the field index. Nothing was written." >&2 ;;
        # <landed-known> is EMPTY: this run does not know whether the conversion landed.
        000|5*) _kbc_unverified "field retype" "'$fkey'" "The conversion request $KBC_WRITE_FAULT. $(_kbc_field_conversion_rerun_note "$have_options" "" "" "$from" "$to")" || true ;;
        422)
            # THREE shapes of a 422. The conversion's own refusals carry `meta`: one for the type pair, one for
            # offending cards, which has `meta.offenders`. The option RULES answer with a plain validation error
            # without `meta`, which must not be reported as a type pair that has no conversion.
            if [[ -z "$readable" ]]; then
                echo "kbcard: the conversion was REFUSED and no refusal could be read out of the body — nothing was written, and this run cannot say which rule or which cards refused it." >&2
            elif [[ "$(kb_parse_resp "$resp" -r 'has("meta")')" != "true" ]]; then
                # The server's rules are not listed here: a copy would drift. The body above names the rule.
                echo "kbcard: the server REFUSED this request as invalid — nothing was written, and no card value was examined. The message above IS the rule that refused it: every rule about --options is the server's, and they all answer here." >&2
            elif [[ "$(kb_parse_resp "$resp" -r '.meta | has("offenders")')" != "true" ]]; then
                # Decided on the two types, before a card was read: no card is at fault.
                echo "kbcard: the server defines NO conversion from '$from' to '$to' — this is refused on the TYPE PAIR, before any card value is read, so nothing on the board is at fault and nothing was written." >&2
            else
                local oc shown
                oc="$(kb_parse_resp "$resp" -r '.meta.offender_count // 0')"
                shown="$(kb_parse_resp "$resp" -r '.meta.offenders | length')"
                # ZERO offenders does occur: with --accept-ref-impact, when the ref impact has disappeared between
                # this run's two calls. The fault is then the request, and there are no cards to look for.
                if [[ "$oc" == "0" ]]; then
                    echo "kbcard: the server REFUSED the conversion while naming NO offending card — NOTHING was written. The board WAS scanned and no card value blocks the conversion, so what was refused is the REQUEST: the server's message above is the rule that refused it. The shape this run can reach is an acknowledgement the scan no longer agrees with (the correlation move --accept-ref-impact acknowledged is gone from the set re-derived under the row lock) — re-run PLAIN, without the flag, and the conversion may simply carry." >&2
                else
                    echo "kbcard: $oc card value(s) block this conversion — NOTHING was written. The whole board is scanned BEFORE anything is written, so this refusal IS the preflight: there is no separate check mode over HTTP." >&2
                fi
                kb_parse_resp "$resp" -r "$KB_JQ_C0_DEFS"'.meta.offenders[]? | "kbcard:   card \(.task_id) [\(.category)] \(.reason) — value: \(.value)" | c0_header' >&2
                # Read BEFORE the truncation notice, whose advice depends on it.
                local ref_ids
                ref_ids="$(kb_parse_resp "$resp" -c '.meta.ref_impact_task_ids // empty')"
                if [[ "$(kb_parse_resp "$resp" -r '.meta.offenders_truncated // false')" == "true" ]]; then
                    # meta.ref_impact_task_ids is present only when every BLOCKING offender is a ref-impact
                    # one. Then there is nothing to fix, and "fix these and re-run" would be false.
                    if [[ -n "$ref_ids" && "$ref_ids" != "[]" ]]; then
                        echo "kbcard:   ⚠ the server caps the list it names: $shown of $oc offender(s) are named above, and the cap applies to the refusal itself, so re-running does not widen it. There is nothing to FIX here — a ref-impact refusal is acknowledged, not repaired, and the full uncapped card-id set is named below." >&2
                    else
                        echo "kbcard:   ⚠ the server caps the list: $shown of $oc offender(s) are named above, and the cap applies to the refusal itself, so re-running unchanged does not widen it. Fix the named ones and re-run: the next refusal names the next batch." >&2
                    fi
                fi
                if [[ -n "$ref_ids" && "$ref_ids" != "[]" ]]; then
                    echo "kbcard:   the cards whose external-reference correlation this conversion would MOVE: $(jq -r 'map(tostring) | join(", ")' <<<"$ref_ids")" >&2
                fi
            fi ;;
        *) echo "kbcard: the conversion was refused (HTTP $http) — nothing was written." >&2 ;;
    esac
    return 0
}

# _kbc_field_census_scope_note <key> <server-scanned> <converted-count>: what the restamp pass can and cannot
# say, printed at the end of every line that could be read as "the field is done".
# The conversion reaches EVERY carrier of the key; this pass sees only live, non-archived ones. Comparing
# the two counts can PROVE that carriers remain and can never rule it out: they are taken at different
# moments, so a new live carrier can hide an archived one, and after the server's no-op the converted
# count measures nothing. So the note is UNCONDITIONAL on those lines.
_kbc_field_census_scope_note() {
    local fkey="$1" scanned="$2" n_conv="$3" why
    if [[ -n "$scanned" ]]; then
        why="the server's own converted count ($n_conv) is not more than this census returned — a FLOOR, not a proof, because the two are counts taken at different moments rather than sets: a carrier entering the live set between the conversion and this read masks an archived one, one for one"
    else
        why="the server converted NOTHING on this run (it answered the same-type no-op, so no scan ran and its converted count measures no population at all) — this run had nothing to compare its census against"
    fi
    printf '%s' "⚠ SCOPE: this is a statement about the cards this pass can SEE, not about '$fkey'. $(_kbc_field_census_population_note "$fkey"), while the conversion's population is EVERY carrier of the key including archived and soft-deleted ones; those were never read here, and $why. A remainder can be PROVEN by this pass and never ruled out by it."
}

# _kbc_field_rerun_note <finishable-count> <notdl-count>: what running the command again does. A value that
# is not a DL number is refused by kb_dl_canon on every pass, so it needs the VALUE corrected and not
# another run. That sentence is CONDITIONAL, unlike the scope note above, because it is a property of THIS
# board on THIS run. Do not make the two alike.
_kbc_field_rerun_note() {
    local finishable="$1" n_notdl="$2" note
    if [[ "$finishable" -gt 0 ]]; then
        note="Re-running this exact command finishes the $finishable card(s) above that a re-run can finish: the conversion half is now a server-side no-op, and a card already holding the canonical form is left unwritten."
    else
        note="Re-running this exact command would change NOTHING: nothing reported above is something a re-run acts on."
    fi
    [[ "$n_notdl" -gt 0 ]] && note="$note The $n_notdl NOT-a-DL-number value(s) are not among them: kb_dl_canon refuses the same stored value identically on every pass, so those need the VALUE corrected, never another run."
    printf '%s' "$note"
}

# _kbc_field_restamp_dl <key> <converted-count> <server-scanned>: --restamp-dl's pass, AFTER a conversion
# that the server has committed. The conversion turns the number 1 into the string "1", never into
# "DL-0001". The server correlates both as one key, but a search filter written as `DL-0001` does not
# match a card that stores "1". Every value goes through kb_dl_canon, the ONE renderer of a DL number: a
# DL-%04d here would be a second one.
#
# The outcomes are reported apart, because "verified" is true of only some of them:
#   done_ids      written, then RE-READ and confirmed.
#   already       the board read already shows the canonical form, so nothing is written.
#   patch_failed  the server answered non-2xx below 500, so nothing was written.
#   lost          the PATCH's answer was lost (_kbc_send): neither verified nor untouched.
#   mismatch      written, and the re-read shows another value.
#   unread        the re-read failed, or had no readable value: do not say that the old value is there.
#   notdl         the value cannot be made canonical. Never written and never counted as done.
#   unseen        the conversion converted MORE carriers than this pass can see.
#
# <converted-count> is the server's meta.converted_task_count, which counts every carrier.
# <server-scanned> is non-empty when the server SCANNED: a conversion without carriers and the same-type
# no-op both report a count of 0.
# The lines below that say "re-run this exact command" are right only because no run with --options gets
# here: --restamp-dl requires --to string, and the server refuses --options with that before any 2xx. If
# either changes, these lines need _kbc_field_conversion_rerun_note too.
_kbc_field_restamp_dl() {
    local fkey="$1" n_conv="${2:-}" scanned="${3:-}" rows len i tid stored shown canon want body resp got unseen=0 wrc
    local -a done_ids=() already=() patch_failed=() lost=() mismatch=() unread=() notdl=()
    rows="$(_kbc_field_populated "$fkey")" || {
        echo "kbcard: ⚠ the conversion LANDED, but --restamp-dl did NOT run: the board read above did not return a complete card list, and a canonicalization pass over a partial board leaves an unknown remainder. No card was rewritten. Re-run this exact command once the board reads whole — the conversion half is then a server-side no-op." >&2
        return 1
    }
    len="$(jq 'length' <<<"$rows")"
    # The conversion also reached carriers the board read above does not return. They are REPORTED and not
    # written: changing trashed cards is not this pass's decision. kb_is_uint, because the count is text from
    # the server.
    if kb_is_uint "$n_conv" && [[ "$n_conv" -gt "$len" ]]; then
        unseen=$(( n_conv - len ))
    fi
    if [[ "$len" -eq 0 ]]; then
        if [[ "$unseen" -gt 0 ]]; then
            echo "kbcard: ⚠ --restamp-dl canonicalized NOTHING and cannot say the field is done: no card this pass can SEE carries '$fkey', yet the conversion converted $n_conv card value(s). All $unseen of them are archived or soft-deleted carriers no board read this tool makes returns; each still holds what the conversion left it with, and un-archiving one puts a non-canonical value into the live set." >&2
            return 1
        fi
        # NOT "no card carries '$fkey'": every carrier can be archived while this reads zero.
        echo "kbcard: --restamp-dl: no card this pass can SEE carries '$fkey' — nothing here to canonicalize. $(_kbc_field_census_scope_note "$fkey" "$scanned" "$n_conv")" >&2
        return 0
    fi
    for ((i = 0; i < len; i++)); do
        tid="$(jq -r --argjson i "$i" '.[$i].task_id' <<<"$rows")"
        # As TEXT, so that kb_dl_canon can refuse a container or a number instead of reading an empty string.
        stored="$(jq -r --argjson i "$i" '.[$i].value | if type == "string" then . else tojson end' <<<"$rows")"
        # kb_dl_canon's own message would print the stored value raw. The summary below names every
        # refused value through c0_header, which is for DISPLAY only: the checks read $stored.
        if ! canon="$(kb_dl_canon "$stored" 2>/dev/null)"; then
            shown="$(jq -r --argjson i "$i" "$KB_JQ_C0_DEFS"'.[$i].value | if type == "string" then c0_header else c0_json end' <<<"$rows")"
            notdl+=("$tid ('$shown')")
            continue
        fi
        if [[ "$stored" == "$canon" ]]; then
            already+=("$tid")
            continue
        fi
        body="$(jq -nc --arg k "$fkey" --arg v "$canon" '{payload: {($k): $v}}')"
        # The board merges a payload PATCH per key, so the card's other keys are untouched.
        wrc=0; _kbc_send kb_api PATCH "/tasks/$tid.json" "$body" >/dev/null || wrc=$?
        case "$wrc" in
            0) ;;
            "$KBC_RC_UNVERIFIED") lost+=("$tid"); continue ;;
            *) patch_failed+=("$tid"); continue ;;
        esac
        # A fresh GET, never the PATCH's own answer. Both sides are JSON texts, so the type is compared too.
        resp="$(kb_api GET "/tasks/$tid.json")" || { unread+=("$tid"); continue; }
        # shellcheck disable=SC2016  # $k is a jq --arg, not a shell variable
        got="$(kb_parse_resp "$resp" -c --arg k "$fkey" '.data.payload[$k]')"
        want="$(jq -nc --arg v "$canon" '$v')"
        if [[ -z "$got" ]]; then
            unread+=("$tid")
        elif [[ "$got" == "$want" ]]; then
            done_ids+=("$tid")
        else
            mismatch+=("$tid")
        fi
    done

    # NO LINE BELOW MAY CLAIM THAT THE FIELD IS DONE, this one included (_kbc_field_census_scope_note).
    if [[ ${#patch_failed[@]} -eq 0 && ${#lost[@]} -eq 0 && ${#mismatch[@]} -eq 0 && ${#unread[@]} -eq 0 && ${#notdl[@]} -eq 0 && "$unseen" -eq 0 ]]; then
        echo "kbcard: --restamp-dl: ${#done_ids[@]} of $len card value(s) canonicalized and verified, ${#already[@]} already canonical (left unwritten). $(_kbc_field_census_scope_note "$fkey" "$scanned" "$n_conv")" >&2
        return 0
    fi
    # What another run ACTS on: not the values that are no DL number, and not $unseen.
    local finishable=$(( ${#patch_failed[@]} + ${#lost[@]} + ${#mismatch[@]} + ${#unread[@]} ))
    echo "kbcard: ⚠ the conversion LANDED, but --restamp-dl did not finish: ${#done_ids[@]} of $len card value(s) canonicalized and verified, ${#already[@]} already canonical." >&2
    if [[ ${#patch_failed[@]} -gt 0 ]]; then
        echo "kbcard:   the restamp PATCH was REFUSED on ${#patch_failed[@]} card(s): ${patch_failed[*]} — nothing was written to them; the status of each is above." >&2
    fi
    if [[ ${#lost[@]} -gt 0 ]]; then
        echo "kbcard:   the restamp PATCH is UNVERIFIED on ${#lost[@]} card(s): ${lost[*]} — no answer came back, or the board answered with a server error, so this run CANNOT say whether they were rewritten. Re-run this exact command: a card already holding the canonical form is left unwritten, and one that does not is rewritten and re-read." >&2
    fi
    if [[ ${#mismatch[@]} -gt 0 ]]; then
        echo "kbcard:   read back a DIFFERENT value on ${#mismatch[@]} card(s): ${mismatch[*]} — they do not hold the canonical form (the write did not land, or something rewrote them between it and this read), so a DSL filter spelled DL-NNNN will silently skip each of them." >&2
    fi
    if [[ ${#unread[@]} -gt 0 ]]; then
        echo "kbcard:   the verification read could not observe ${#unread[@]} card(s): ${unread[*]} — their state is UNKNOWN (the GET failed, or returned a body no value could be read out of); the restamp may well have landed. Re-running is idempotent: re-run and re-read them." >&2
    fi
    if [[ ${#notdl[@]} -gt 0 ]]; then
        echo "kbcard:   NOT a DL number, so nothing was written: ${notdl[*]} — the conversion still landed on these cards; only their canonicalization was skipped, and a DSL filter spelled DL-NNNN will not match them." >&2
    fi
    if [[ "$unseen" -gt 0 ]]; then
        echo "kbcard:   OUTSIDE THIS PASS ENTIRELY: the conversion converted $n_conv card value(s), $unseen more than the $len this board read returns. The server converts every carrier keyed by '$fkey' INCLUDING archived and soft-deleted cards; this census reads neither, so those $unseen value(s) were never read and never written, and this run makes no claim about them. Each still holds what the conversion left it with, and un-archiving or restoring one puts a non-canonical value back into the live set — canonicalize it by making the card visible to a board read and re-running, or server-side." >&2
        echo "kbcard:   $(_kbc_field_rerun_note "$finishable" "${#notdl[@]}") And no re-run reaches the $unseen carrier(s) above at all." >&2
        return 1
    fi
    echo "kbcard:   $(_kbc_field_rerun_note "$finishable" "${#notdl[@]}")" >&2
    # A lost answer is the outcome only when no card is KNOWN to be left undone.
    [[ ${#lost[@]} -eq 0 || $(( ${#patch_failed[@]} + ${#mismatch[@]} + ${#notdl[@]} )) -gt 0 ]] || return "$KBC_RC_UNVERIFIED"
    return 1
}

_kbc_field_retype() {
    local field="" to="" options="" have_options="" accept_ref="" restamp_dl=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --field)              kb_require_value "$1" "${2:-}" || return 2; field="$2"; shift 2 ;;
            --to)                 kb_require_value "$1" "${2:-}" || return 2; to="$2"; shift 2 ;;
            --options)            kb_require_value "$1" "${2:-}" || return 2; options="$2"; have_options=1; shift 2 ;;
            --accept-ref-impact)  accept_ref=1; shift ;;
            --restamp-dl)         restamp_dl=1; shift ;;
            *) _kbc_unknown_arg "field retype" "$1"; return 2 ;;
        esac
    done
    [[ -z "$field" ]] && { echo "kbcard: field retype requires --field <name|id>" >&2; return 2; }
    [[ -z "$to" ]]    && { echo "kbcard: field retype requires --to <${_KBC_FIELD_TYPES[*]}>" >&2; return 2; }
    _kbc_field_require_type "$to" || return 2
    if [[ -n "$restamp_dl" && "$to" != "string" ]]; then
        echo "kbcard: --restamp-dl canonicalizes to the DL-NNNN string form, so it requires --to string (got '$to')" >&2
        return 2
    fi

    local fields fld fid fkey ftype
    fields="$(_kbc_fetch_fields)" || return 1
    fld="$(_kbc_field_resolve "$field" "$fields")" || return 2
    fid="$(jq -r '.id' <<<"$fld")"
    fkey="$(jq -r '.key' <<<"$fld")"
    ftype="$(jq -r '.type' <<<"$fld")"

    # --options is a PASSTHROUGH: when options are required, allowed or prohibited is the server's rule,
    # and a copy here would drift from it. _kbc_field_option_values adds the two rules of this tool.
    local opts=""
    if [[ -n "$have_options" ]]; then
        opts="$(_kbc_field_option_values "$options")" || return 2
        opts="$(jq -c 'map({value: .})' <<<"$opts")"
    fi

    # from_type is ALWAYS sent: if another conversion changed the type since the read above, the server
    # then answers 412 and writes nothing.
    local body
    body="$(jq -nc --arg t "$to" --arg f "$ftype" '{type: $t, from_type: $f}')"
    [[ -n "$opts" ]] && body="$(jq -c --argjson o "$opts" '. + {options: $o}' <<<"$body")"

    local http resp ref_ids="" _kbx wrc=0
    _kbc_field_change_type_call http resp "$fid" "$body" || wrc=$?

    # From the FIRST answer only: this is the set the handshake may acknowledge.
    if [[ "$http" == "422" ]]; then
        ref_ids="$(kb_xtrace_off; kb_parse_resp "$resp" -c '.meta.ref_impact_task_ids // empty')"
    fi

    # THE REF-IMPACT HANDSHAKE IS TWO CALLS, and the first is never skipped, not even with the flag. The
    # server refuses an acknowledgement of any other set of cards than the one it derives, so the flag
    # acknowledges EXACTLY the ids THIS run was shown, never a guessed set or one from an earlier run.
    if [[ -n "$accept_ref" && -n "$ref_ids" && "$ref_ids" != "[]" ]]; then
        echo "kbcard: --accept-ref-impact: the server's refusal names $(jq 'length' <<<"$ref_ids") card(s) whose external-reference correlation this conversion MOVES — re-sending with exactly that set acknowledged." >&2
        ( kb_xtrace_off; kb_parse_resp "$resp" -r "$KB_JQ_C0_DEFS"'.meta.offenders[]? | select(.category == "ref_impact") | "kbcard:   card \(.task_id): \((.refs_before // []) | join(" "))  ->  \((.refs_after // []) | join(" "))" | c0_header' ) >&2
        # The server caps meta.offenders and not meta.ref_impact_task_ids, so this path can acknowledge more moves
        # than it prints. meta.offenders_truncated does not tell: it is about the whole offender list.
        local shown_ref n_ref
        shown_ref="$(kb_xtrace_off; kb_parse_resp "$resp" -r '[.meta.offenders[]? | select(.category == "ref_impact")] | length')"
        n_ref="$(jq 'length' <<<"$ref_ids")"
        if kb_is_uint "$shown_ref" && [[ "$shown_ref" -lt "$n_ref" ]]; then
            echo "kbcard:   ⚠ the server CAPS the list it names: $shown_ref of the $n_ref moves being acknowledged are shown above, and the acknowledgement covers all $n_ref — including the ones no run has printed (the cap applies to the refusal itself, so re-running does not widen it)." >&2
        fi
        body="$(jq -c --argjson ids "$ref_ids" '. + {acknowledge_ref_impact: $ids}' <<<"$body")"
        _kbc_field_change_type_call http resp "$fid" "$body" || wrc=$?
    fi

    if [[ ! "$http" =~ ^2 ]]; then
        # Untraced, because the report reads the whole body. A refusal with no body is shown as its status.
        kb_xtrace_off _kbx
        [[ -n "$resp" ]] || resp="$http"
        _kbc_field_change_type_report "$fid" "$http" "$resp" "$fkey" "$ftype" "$to" "$have_options"
        kb_xtrace_restore _kbx
        if [[ -z "$accept_ref" && -n "$ref_ids" && "$ref_ids" != "[]" ]]; then
            echo "kbcard:   To accept exactly those moves, re-run with --accept-ref-impact: it makes this same un-acknowledged call FIRST and acknowledges the set the server reports on THAT run — never a set carried over from this one." >&2
        fi
        [[ "$wrc" -ne 0 ]] || wrc=1
        return "$wrc"
    fi

    local row from_t to_t n_conv
    row="$(kb_xtrace_off; kb_parse_resp "$resp" "$_KBC_FIELD_JQ .data | kbc_field_row")"
    from_t="$(kb_xtrace_off; kb_parse_resp "$resp" -r '.meta.from_type // empty')"
    to_t="$(kb_xtrace_off; kb_parse_resp "$resp" -r '.meta.to_type // empty')"
    n_conv="$(kb_xtrace_off; kb_parse_resp "$resp" -r '.meta.converted_task_count // empty')"
    # The conversion LANDED, but what the definition now is is unread, so the restamp pass must not run.
    if [[ -z "$row" || -z "$to_t" ]]; then
        # One 2xx body parses and still gives no row: a definition with an option set kbcard cannot read.
        local unread_why="nothing could be read out of its body"
        kb_xtrace_off _kbx
        _kbc_field_opts_check "[$(kb_parse_resp "$resp" -c '.data | objects')]" \
            || unread_why="the definition it echoes carries option entries kbcard cannot read (named above)"
        kb_xtrace_restore _kbx
        # <landed-known> is 1, because the server does not answer 2xx for a refusal.
        _kbc_unverified "field retype" "'$fkey'" "The conversion returned HTTP $http and $unread_why, so this run cannot say what the definition now is. $(_kbc_field_conversion_rerun_note "$have_options" "$restamp_dl" 1 "$ftype" "$to")"
        return $?
    fi

    # READ BACK off the board index, and BEFORE the restamp pass, which must not rewrite values for a type
    # that is not confirmed.
    local after fld_after now_t
    after="$(_kbc_fetch_fields)" || {
        _kbc_unverified "field retype" "'$fkey'" "The conversion answered HTTP $http and the board's field set could not be re-read, so the definition's type is UNMEASURED. Treat the conversion as LANDED — the server does not answer 2xx for a refusal — and re-read with 'field list' before running --restamp-dl."
        return $?
    }
    fld_after="$(jq -c --argjson id "$fid" 'first(.[]? | select(.id == $id)) // empty' <<<"$after")"
    if [[ -z "$fld_after" ]]; then
        echo "kbcard: field retype '$fkey': HARD FAILURE — the conversion answered HTTP $http and field id $fid is no longer defined on board $KB_BOARD_ID at all. The status is not the conversion; the read-back is." >&2
        return 1
    fi
    now_t="$(jq -r '.type // "null"' <<<"$fld_after")"
    if [[ "$now_t" != "$to" ]]; then
        echo "kbcard: field retype '$fkey': HARD FAILURE — the conversion answered HTTP $http and the board still declares '$fkey' as type '$now_t', not the '$to' this call asked for. Every DSL filter on that key is matching the OLD type. The status is not the conversion; the read-back is." >&2
        return 1
    fi
    # The server answers a repeated command, whose type is already the target, as a no-op. $scanned tells the
    # restamp pass so, because `converted_task_count: 0` cannot.
    local scanned=""
    if [[ "$from_t" == "$to_t" ]]; then
        echo "kbcard: field '$fkey' is already type '$to_t' on board $KB_BOARD_ID — the server converted nothing (no scan, no write)" >&2
    else
        scanned=1
        echo "kbcard: field '$fkey' (id $fid) converted $from_t -> $to_t on board $KB_BOARD_ID; the server converted $n_conv card value(s) in the SAME transaction, and rebuilt the search index for '$fkey'" >&2
    fi

    # --options REPLACES the whole option set, and a comma list has no labels, so between the two option
    # types it destroys every label the definition had. Said AFTER the 2xx: a refusal loses nothing.
    if [[ -n "$have_options" ]] && _kbc_field_type_takes_options "$from_t" && _kbc_field_type_takes_options "$to_t"; then
        local lost
        local unread
        lost="$(jq -r "$_KBC_FIELD_JQ$KB_JQ_C0_DEFS"'[(.options | arrays, objects)[] | select(kbc_opt_readable) | objects
                                         | select(.label != null and .label != .value) | "\(.value)=\(.label)"] | join(", ") | c0_header' <<<"$fld")"
        unread="$(jq -c "$_KBC_FIELD_JQ"'kbc_opt_unreadable | select(. != [])' <<<"$fld")"
        [[ -z "$unread" ]] || echo "kbcard: ⚠ --options REPLACES the whole option set, so the entries '$fkey' carried that kbcard cannot read are GONE too, whatever labels they held: $unread" >&2
        [[ -z "$lost" ]] || echo "kbcard: ⚠ --options REPLACES the whole option set and a comma list carries no labels, so the label(s) '$fkey' carried are GONE: $lost — every value now has label = value, the server's default for an omitted label. Between two option types, OMITTING --options carries the existing set over verbatim, labels included." >&2
    fi
    printf '%s\n' "$row"

    [[ -n "$restamp_dl" ]] || return 0
    _kbc_field_restamp_dl "$fkey" "$n_conv" "$scanned"
}

cmd_field() {
    local sub="${1:-}"
    [[ -z "$sub" ]] && { echo "kbcard: field requires a sub-verb: list | create | delete | retype | set-options" >&2; return 2; }
    shift
    # Only `retype` calls kb_api_status_var and kb_mask_token, the latter after its POST, so both are asked
    # for here and not in main. Asking for the first is enough: a lib that defines it defines the other.
    if [[ "$sub" == retype ]] && ! declare -F kb_api_status_var >/dev/null; then
        _kbc_lib_unruled "field retype" "the conversion" kb_api_status_var undefined
        return 2
    fi
    case "$sub" in
        list)        _kbc_field_list "$@" ;;
        create)      _kbc_field_create "$@" ;;
        delete)      _kbc_field_delete "$@" ;;
        retype)      _kbc_field_retype "$@" ;;
        set-options) _kbc_field_set_options "$@" ;;
        *) echo "kbcard: unknown field sub-verb '$sub' (expected: list | create | delete | retype | set-options)" >&2; return 2 ;;
    esac
}
