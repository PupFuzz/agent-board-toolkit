#!/usr/bin/env bash
# kbcard-lost-answer-selftest.sh — a change that was sent and whose answer was lost is rc 3, never
# rc 1. It covers:
#   - a real HTTP server on 127.0.0.1 that stores the request and closes the connection;
#   - every request in kbcard that changes the board, over a faked kanban: no answer and a 5xx are
#     rc 3 and say so, a 4xx is rc 1 and does not;
#   - the source of kbcard: each such request goes through _kbc_send or _kbc_write, and the calls
#     driven here are all of them.
# It says nothing about the owner claim of `move --stamp-owner`, which the shared lib sends.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
kb_stub_scrub_env

# ---------------------------------------------------------------------------
echo "== a server that stores the comment, then closes the connection =="
cat > "$TMP/server.py" <<'PY'
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        with open(sys.argv[1], "ab") as f:
            f.write(self.path.encode() + b" " + body + b"\n")
        self.close_connection = True
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
print(s.server_port, flush=True)
s.serve_forever()
PY
: > "$TMP/stored"
exec {_srv}< <(exec timeout 60 python3 -I "$TMP/server.py" "$TMP/stored")
_srv_pid=$!
read -r _port <&"$_srv"
mkdir "$TMP/real"
printf '%s\n' "KBCARD_API=http://127.0.0.1:$_port/api/v3" 'KANBAN_EXPECTED_HOST=127.0.0.1' \
    "KBCARD_TOKEN_FILE='$TMP/real/token'" > "$TMP/real/.kanban-host.env"
echo not-a-token > "$TMP/real/token"
echo 'KB_BOARD_ID=42' > "$TMP/real/.kanban-dev-board.env"
rc=0
out="$(env -i HOME="$TMP/real" PATH="$PATH" "$BIN" --board dev comment --task 5 --content 'one line' 2>"$TMP/e")" || rc=$?
err="$(cat "$TMP/e")"
kill "$_srv_pid"; exec {_srv}<&-
eq "the server holds the comment" '/api/v3/tasks/5/comments.json {"content":"one line"}' "$(cat "$TMP/stored")"
eq "rc 3, nothing on stdout" "3|" "$rc|$out"
eq "…and it is called unverified, once" "1" "$(grep -c 'UNVERIFIED WRITE' <<<"$err" || true)"
eq "…says what sending it again would do" "true" "$(has 'sending it again posts it twice' "$err")"

# ---------------------------------------------------------------------------
echo "== every request that changes the board, over the faked kanban =="
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49' 'export KB_TYPE_FR=7'
kb_stub_board_config other 77 'export KB_STAGE_BACKLOG=78'
kb_stub_install
export KBCARD_BOARD_ENV="$HOME/.kanban-dev-board.env"
export COORD_CONFIG="$TMP/coord.json"
jq -n --arg h "$KB_STUB_HOST" '{project: "proj", project_name: "proj", roster: [{name: "impl", kanban_user_id: {($h): 7}}]}' > "$COORD_CONFIG"
# LOST names the request that is failed, as "<METHOD> <end of its path>", and ANSWER how; every other
# request is served. DELETED is what a re-read of the card says about the trash.
export LOST="" ANSWER="" DELETED=null
kb_stub_route() {
    local path="${2#*/api/v3}"
    if [[ -n "$LOST" && "$1 $path" == "${LOST% *} "*"${LOST#* }" ]]; then printf '%s' "$ANSWER"; return; fi
    case "$1 $path" in
        "GET /tasks/search.json"*) printf '200\n{"data":[{"id":505,"name":"probe","tags":["owner:proj/impl"],"assigned_user_id":null,"payload":{"dl_number":"7"}}],"meta":{"total":1}}' ;;
        "GET /tasks/"*) printf '200\n{"data":{"id":505,"board_id":42,"assigned_user_id":null,"payload":{},"tags":[],"deleted_at":%s,"linked_tasks":[{"id":600,"direction":"outgoing","relation_type":"blocks","task_link_id":9}],"linked_tasks_truncated":false}}' "$DELETED" ;;
        "GET /boards/"*) printf '200\n{"data":[{"id":3,"key":"size","label":"Size","type":"enum","options":[{"value":"s","label":"s"}]},{"id":4,"key":"dl_number","label":"DL","type":"string"}]}' ;;
        "PATCH /tasks/"*) printf '200\n{"data":{"id":505,"name":"probe","workflow_stage_id":49}}' ;;
        "POST /custom_fields/4/"*) printf '200\n{"data":{"id":4,"key":"dl_number","label":"DL","type":"string"},"meta":{"from_type":"string","to_type":"string","converted_task_count":0}}' ;;
        *) printf '599\nunserved' ;;
    esac
}
export -f kb_stub_route

# "<function that sends it> | <METHOD> <end of the path> | <kbcard arguments>"
CASES=(
    'cmd_create_card | POST /tasks.json | create-card --type fr --name probe --description d'
    '_kbc_stage_patch | PATCH /tasks/505.json | move --task 505 --column in_progress'
    '_kbc_stage_patch | PATCH /tasks/505.json | patch --task 505 --version v1'
    'cmd_reorder | PUT /tasks/reorder.json | reorder --ids 505 --placement top'
    'cmd_owner_migrate | PATCH /tasks/505.json | owner-migrate --apply'
    'cmd_link | POST /task_links.json | link --from 505 --to 600 --relation blocks'
    'cmd_unlink | DELETE /task_links/9.json | unlink --link-id 9 --on 505'
    'cmd_comment | POST /tasks/505/comments.json | comment --task 505 --content x'
    'cmd_archive | PATCH /tasks/505.json | archive --task 505 --force'
    'cmd_delete | PATCH /tasks/505.json | delete --task 505 --hard --yes'
    'cmd_delete | POST /tasks/505/force-delete.json | delete --task 505 --hard --yes'
    '_kbc_field_set_options | PATCH /custom_fields/3.json | field set-options --field size --options s,m'
    '_kbc_field_create_call | POST /boards/42/custom_fields.json | field create --key k --label L --type string'
    '_kbc_field_delete_call | DELETE /custom_fields/3.json | field delete --field size'
    '_kbc_field_change_type_call | POST /custom_fields/3/change-type.json | field retype --field size --to string'
    '_kbc_field_restamp_dl | PATCH /tasks/505.json | field retype --field dl_number --to string --restamp-dl'
)
for case_ in "${CASES[@]}"; do
    fn="${case_%% | *}"; args="${case_##* | }"; LOST="${case_#* | }"; LOST="${LOST% | *}"
    DELETED=null; [[ "$LOST" != *force-delete* ]] || DELETED='"2026-01-01"'
    for ANSWER in '!curl 52' '!curl 28' $'500\n{"message":"boom"}' $'503\n'; do
        # shellcheck disable=SC2086  # a deliberate word-split of the arguments
        kbc $args
        eq "$fn, kbcard $args, answer '${ANSWER%%$'\n'*}': rc 3" "3" "$rc"
        eq "…sent once, and called UNVERIFIED" "1|true" \
           "$(kb_stub_count "${LOST% *}" "${LOST#* }")|$(has UNVERIFIED "$err")"
    done
    ANSWER=$'422\n{"message":"no"}'
    # shellcheck disable=SC2086
    kbc $args
    eq "control: $fn, kbcard $args, answer 422: rc 1, not UNVERIFIED" "1|false" "$rc|$(has UNVERIFIED "$err")"
done
LOST='PATCH /tasks/505.json' ANSWER='!curl 52' DELETED=null
kbc delete --task 505 --hard --yes
eq "delete --hard, soft step lost: no force-delete goes out, and it says so" "0|true" \
   "$(kb_stub_count POST force-delete)|$(has 'NO force-delete was sent' "$err")"

# ---------------------------------------------------------------------------
echo "== move-board: the re-read decides after a lost answer =="
export MOVED=""
kb_stub_route() {
    case "$1 $2" in
        POST*) printf '%s' "$ANSWER" ;;
        GET*/tasks/505.json*)
            if [[ -n "$MOVED" ]] && grep -q '^POST' "$KB_STUB_LOG"; then
                printf '200\n{"data":{"id":505,"board_id":77,"workflow_stage_id":78,"card_type_id":null,"swimlane_id":null,"payload":{}}}'
            elif [[ -n "$REREAD" ]] && grep -q '^POST' "$KB_STUB_LOG"; then printf '%s' "$REREAD"
            else printf '200\n{"data":{"id":505,"board_id":42,"workflow_stage_id":48,"payload":{}}}'; fi ;;
        *) printf '599\nunserved' ;;
    esac
}
export REREAD=""
for ANSWER in '!curl 52' $'500\n{"message":"boom"}'; do
    a="${ANSWER%%$'\n'*}"
    MOVED=1 kbc move-board --task 505 --to-board other --column backlog --yes
    eq "answer '$a', the card is on the target board: rc 0" "0|true" "$rc|$(has 'the re-read shows the move landed anyway' "$err")"
    MOVED="" kbc move-board --task 505 --to-board other --column backlog --yes
    eq "answer '$a', the card did not move: rc 1" "1|true" "$rc|$(has 'it did not move' "$err")"
    REREAD='!curl 7' MOVED="" kbc move-board --task 505 --to-board other --column backlog --yes
    eq "answer '$a', the re-read fails too: rc 3" "3|true" "$rc|$(has 'UNVERIFIED WRITE' "$err")"
done

# ---------------------------------------------------------------------------
echo "== the source: every such request goes through the wrapper, and is driven above =="
# calls <file> <method regex> — "<function>\t<the whole command>" for each call of a lib sender whose
# method matches. Continuation lines are joined, comments do not match.
calls() {
    awk -v method="$2" '/^[a-zA-Z_][a-zA-Z0-9_]*\(\)/ { fn = $1; sub(/\(.*/, "", fn) }
         /^[[:space:]]*#/ { next }
         { line = line $0 }
         /\\$/ { sub(/\\$/, " ", line); next }
         { if (line ~ "(kb_api|kb_api_status|kb_stage_write|kb_api_status_var +[^ ]+ +[^ ]+) +" method) print fn "\t" line
           line = "" }' "$1"
}
# writes <file> — those with a method that changes the board.
writes() { calls "$1" '"?(POST|PUT|PATCH|DELETE)"?( |$)'; }
# unwrapped <file> — the function of each of those that does not name the wrapper before the sender.
unwrapped() { writes "$1" | awk -F'\t' '$2 !~ /_kbc_(send|write) .*kb_(api|api_status_var|stage_write) /{ print $1 }'; }
_kbc_whole "$BIN" > "$TMP/whole"
eq "no request bypasses it" "" "$(unwrapped "$TMP/whole")"
eq "the functions that send one are the ones driven here, and move-board" \
   "$({ printf '%s\n' "${CASES[@]}" | sed 's/ | .*//'; echo cmd_move_board; } | sort -u)" \
   "$(writes "$TMP/whole" | cut -f1 | sort -u)"
eq "…and so are the requests, counted" \
   "$({ printf '%s\n' "${CASES[@]}" | sed 's/ | [^|]*$//'; echo cmd_move_board; } | sort -u | wc -l | tr -d ' ')" \
   "$(writes "$TMP/whole" | wc -l | tr -d ' ')"
# A sender's method can also be a variable, which writes() cannot read; no call here spells it so.
eq "every sender call names its method in the source" "" "$(calls "$TMP/whole" '"?[$]')"
# planted <sed-script> — the path of kbcard's whole text after the script, which plants one fault.
planted() { sed "$1" "$TMP/whole" > "$TMP/planted"; printf '%s' "$TMP/planted"; }
eq "control: a request taken out of the wrapper is found" "cmd_link" \
   "$(unwrapped "$(planted 's/^    resp="\$(_kbc_write link .*/    resp="$(\\/')")"
eq "control: …and so is one in the field commands' own file" "_kbc_field_delete_call" \
   "$(unwrapped "$(planted 's/^    _kbc_write "field delete" .*/    \\/')")"
# direct_curl <file> — its lines that call curl.
direct_curl() { grep -vE '^[[:space:]]*#' "$1" | grep -E '(^|[|;&( ])curl +-' || true; }
eq "no sender is called with curl directly" "" "$(direct_curl "$TMP/whole")"
eq "control: a curl planted in the field commands' own file is found" "    curl -s x" \
   "$(direct_curl "$(planted 's/^_kbc_field_list() {$/&\n    curl -s x/')")"

_summary "kbcard-lost-answer-selftest"
