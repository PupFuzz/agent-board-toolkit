# shellcheck shell=bash disable=SC1090,SC1091,SC2086
# _kbcard-lib.sh — what the kbcard selftests share. Source it after `_selftest-prelude.sh`, HERE set.
source "$HERE/_kb-api-stub.sh"
BIN="$HERE/../bin/kbcard"
_need -r "$BIN"
source "$BIN"   # main-guarded: defines its functions without running

# An operator's shell may export real ids; no case may pass or fail on them.
unset ${!KB_STAGE_@} ${!KB_USER_@}

# _fresh_home — start a section in a new scratch HOME, with no board environment left from the last one.
_fresh_home() { rm -rf "$TMP"; _mktmp_scratch --home; kb_stub_scrub_env; }

# _kbc_whole <kbcard> — the text of kbcard and of its own files beside it, for a check that reads the source.
_kbc_whole() { cat "$1" "$(dirname "$(readlink -f "$1")")"/_kbc-*.sh; }

# kbc <args…> — run the REAL bin as a process on a fresh request log; sets rc/out/err.
kbc() { kb_stub_reset; rc=0; out="$("$BIN" "$@" 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"; }

# _rmut <tag> <sed-script> <outvar> [<lib-sed-script>] — a copy of kbcard and of the files it sources,
# with ONE guard removed; its path goes to <outvar>. It is the control for a refusal: the same call
# must reach the wire once the guard is gone. The script runs over kbcard and its own files alike,
# so it names the guard and not its file; with a <lib-sed-script> only the lib is changed. A script
# that matches nothing is a failure.
# Never call it in `$(…)`: a `bad` in a subshell prints and is not counted.
_rmut() {
    local dir="$TMP/mut-$1" script="${4:-$2}" src f changed=""
    src="$(dirname "$(readlink -f "$BIN")")"
    _cp_bin "$BIN" "$dir"
    cp "$src/_card-text-rules.json" "$dir/"
    local -a files=("$dir/kbcard" "$dir"/_kbc-*.sh)
    [[ -z "${4:-}" ]] || files=("$dir/_kb-board-lib.sh")
    for f in "${files[@]}"; do
        sed -i "$script" "$f"
        cmp -s "$f" "$src/${f##*/}" || changed=1
    done
    [[ -n "$changed" ]] || bad "_rmut $1: the mutation matched nothing — this control would measure the guard it exists to remove"
    printf -v "$3" '%s' "$dir/kbcard"
}
