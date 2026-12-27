#!/usr/bin/env bash
# curl-error-text-selftest.sh — no tool shows curl's own error text, driven with the real curl.
#
# curl quotes its proxy setting when it cannot use it, password included ("Unsupported proxy syntax
# in 'user:PW/x@host'"). Each request a shipped file makes is run here with such a setting, and the
# made-up password must be absent from stdout, stderr, the failure log and a `bash -x` trace, while
# the tool's own explanation is there. No request leaves the box: curl refuses both settings before
# it opens a connection.
#
# NOT COVERED: `gh` and `git`, which quote a proxy setting in their own messages; a proxy that is
# accepted and then fails; `bash -x` together with `stderr = "-"` in ~/.curlrc.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_shipped-shell-lib.sh"
ROOT="$(cd "$HERE/.." && pwd)"
BIN="$ROOT/bin"
_mktmp_scratch --home

echo "== every shipped file that runs curl is driven below =="
DRIVEN="bin/_kb-board-lib.sh bin/_shellcheck-pinned bin/card-completeness bin/next-dl bin/promote-released-cards bin/release-pr-body"
found="$(while IFS= read -r f; do
    if command grep -qE '^[^#]*(^|[^A-Za-z0-9_-])curl +("\$|-)' "$ROOT/$f"; then printf '%s\n' "$f"; fi
done < <(_shipped_shell_files "$ROOT") | LC_ALL=C sort | paste -sd' ' -)"
eq "the files that run curl are the ones this test drives" "$DRIVEN" "$found"

if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "  skip every row that runs a tool (curl or jq is not on PATH)"
    _summary "curl-error-text-selftest"
    exit 0
fi

PROXIES=('user:PWMARK/x@proxy.invalid:3128' 'bad9://user:PWMARK@proxy.invalid')
unset KBCARD_BOARD_ENV KBCARD_TOKEN_FILE KANBAN_HOST_ENV KANBAN_API_BASE COORD_CREDENTIALS KBCARD_DEBUG
# The real curl without its retry options: they repeat a refused proxy setting for 31 seconds.
mkdir "$TMP/bin"
{
    printf '#!/usr/bin/env bash\nreal=%q\n' "$(command -v curl)"
    cat <<'SHIM'
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --retry|--retry-max-time) shift ;;
        --retry-connrefused) ;;
        *) args+=("$1") ;;
    esac
    shift
done
exec "$real" "${args[@]}"
SHIM
} > "$TMP/bin/curl"
chmod +x "$TMP/bin/curl"
export PATH="$TMP/bin:$PATH"
unset no_proxy NO_PROXY http_proxy https_proxy HTTPS_PROXY all_proxy ALL_PROXY CURL_HOME XDG_CONFIG_HOME
for px in "${PROXIES[@]}"; do
    eq "control: the real curl quotes the password in '${px//PWMARK/…}'" "true" \
       "$(has PWMARK "$(https_proxy="$px" curl -sS https://kanban.invalid 2>&1 || true)")"
done

export GITHUB_TOKEN=made-up-github-token KANBAN_WRITEBACK_TOKEN=made-up-board-token
export KANBAN_EXPECTED_HOST=kanban.invalid KBCARD_API=https://kanban.invalid/api/v3
export KB_LOG_FILE="$TMP/lib.log" KBCARD_LOG_FILE="$TMP/kbcard.log"
printf 'made-up-board-token\n' > "$HOME/.kanban-dev-token"
printf 'export KB_BOARD_ID=42\nexport KBCARD_TOKEN_FILE="%s"\n' "$HOME/.kanban-dev-token" > "$HOME/.kanban-dev-board.env"
printf '{"ref_token_regex":"DL-[0-9]+","promote":{"board_id":"12","released_stage_id":"85","api_base":"https://kanban.invalid/api/v3","source":"*"}}\n' \
    > "$TMP/release-pr.json"
printf 'version 0.0.0\nasset %s.%s %064d\n' "$(uname -s | tr '[:upper:]' '[:lower:]')" "$(uname -m)" 0 > "$TMP/pin"
export SHELLCHECK_PIN_FILE="$TMP/pin" SHELLCHECK_PIN_CACHE="$TMP/sc-cache"

cat > "$TMP/lib-call.sh" <<'CHILD'
source "$1"
KB_API=https://kanban.invalid; KB_TOKEN=made-up-board-token
case "$2" in
    kb_api)        kb_api GET /tasks/1.json ;;
    kb_api_status) kb_api_status GET /tasks/1.json ;;
    fetch)         KB_FETCH_LOUD=1; x="$(kb_xtrace_off; fetch_board_cards "$KB_API" "$KB_TOKEN" 42)"; printf '%s' "$x" ;;
esac
CHILD
{
    printf 'set -euo pipefail\nOWN_PRS=""\nGH_AUTH_HEADER="Authorization: Bearer made-up"\n'
    # shellcheck disable=SC2016
    printf 'die() { printf "release-pr-body: %%s\\n" "$*" >&2; exit 2; }\n'
    _fn_src "$BIN/release-pr-body" _ask_own_prs
    printf '_ask_own_prs acme/widget 0123456789012345678901234567890123456789\n'
} > "$TMP/own-prs.sh"

# _leg <label> <the tool's own words> <script> [arg ...] — one request, with each unusable proxy
# setting: as an operator runs it, with curl's error text sent to stdout by ~/.curlrc, and traced.
_leg() {
    local label="$1" words="$2" px mode all; shift 2
    for px in "${PROXIES[@]}"; do
        for mode in plain curlrc trace; do
            rm -f "$HOME/.curlrc" "$KB_LOG_FILE" "$KBCARD_LOG_FILE"
            if [[ "$mode" == curlrc ]]; then printf 'stderr = "-"\n' > "$HOME/.curlrc"; fi
            local -a run=(bash)
            if [[ "$mode" == trace ]]; then run+=(-x); fi
            (cd "$TMP" && https_proxy="$px" "${run[@]}" "$@") > "$TMP/all" 2>&1 < /dev/null || true
            cat "$KB_LOG_FILE" "$KBCARD_LOG_FILE" >> "$TMP/all" 2>/dev/null || true
            all="$(cat "$TMP/all")"
            eq "$label, ${px%%:*}, $mode: its own words, and no password" "true|false" \
               "$(has "$words" "$all")|$(has PWMARK "$all")"
        done
    done
    rm -f "$HOME/.curlrc"
}

echo "== with a proxy setting curl cannot use, no password is shown =="
_leg "kb_api"                 "curl failed on GET /tasks/1.json: curl: ("         "$TMP/lib-call.sh" "$BIN/_kb-board-lib.sh" kb_api
_leg "kb_api_status"          "curl: ("                                            "$TMP/lib-call.sh" "$BIN/_kb-board-lib.sh" kb_api_status
_leg "fetch_board_cards"      "page 1 read failed for board 42 (curl rc="          "$TMP/lib-call.sh" "$BIN/_kb-board-lib.sh" fetch
_leg "kbcard list"            "page 1 read failed for board 42 (curl rc="          "$BIN/kbcard" --board dev list
_leg "next-dl"                "curl transport failure"                             "$BIN/next-dl" --board dev
_leg "next-dl --peek"         "curl transport failure"                             "$BIN/next-dl" --board dev --peek
_leg "promote-released-cards" "whether the server received it is UNKNOWN (curl exit " "$BIN/promote-released-cards" --config "$TMP/release-pr.json" --dls DL-100
_leg "card-completeness"      "transport failure — curl exit "                        "$BIN/card-completeness" --repo acme/widget --cards 1 --release-head main --integration dev
unset GITHUB_TOKEN GH_TOKEN
_leg "card-completeness, no token" "transport failure — curl exit "                   "$BIN/card-completeness" --repo acme/widget --cards 1 --release-head main --integration dev
_leg "release-pr-body"        "the request did not complete (curl exit "           "$TMP/own-prs.sh"
_leg "_shellcheck-pinned"     "tar.xz (curl exit "                                 "$BIN/_shellcheck-pinned" x.sh

_summary "curl-error-text-selftest"
