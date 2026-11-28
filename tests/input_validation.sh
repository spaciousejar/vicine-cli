#!/bin/sh
# Self-check for the input-validation guards: query encoding, menu indexes and
# the anidb URL gate. Stubbed, no network. Usage: sh tests/input_validation.sh
# shellcheck disable=SC2034  # globals below are read by the sourced vicine functions

. "$(dirname "$0")/lib.sh"
load_vicine
need henc resolve_stream_url select_item cmd_history anidb_curl hicine_token_url

tmp="$(mktemp -d "${TMPDIR:-/tmp}/vicine-input.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
LOG="$tmp/calls"
: > "$LOG"
tmpdir="$tmp"
tmpfile="$tmp/search.json"
tmpfile2="$tmp/item.json"
tmpfile3="$tmp/list.txt"
tmpfile4="$tmp/group.json"
tmpfile5="$tmp/title.json"
histfile="$tmp/history"
HICINE_BASE="https://hicine.test"
curl_exe=curl
curl_to=""
select_nth=""
quality=best
info_only=0

curl() {
    _u="" _o="" _next_out=""
    for a in "$@"; do
        case "$a" in
            http*) _u="$a" ;;
            -o) _next_out=1 ;;
            *) [ -n "$_next_out" ] && { _o="$a"; _next_out=""; } ;;
        esac
    done
    printf '%s\n' "$_u" >> "$LOG"
    case "$_u" in
        */api/links?vcloud=*) printf '%s' '{"tokens":{"t1":{"ts":"1&x=2","sig":"a#b"}}}' ;;
        */go?*) ;;
        */hapi/g?k=*) printf '%s' '{"items":[]}' > "$_o" ;;
    esac
}

# 1. ts/sig come from raw JSON: & and # must not become query separators.
: > "$LOG"
_u="$(resolve_stream_url 'https://p.test/watch?vcloud=v1')"
grep -F 'ts=1%26x%3D2&sig=a%23b' "$LOG" >/dev/null \
    || _fail "go query not encoded: $(tr '\n' ' ' < "$LOG")"
[ "$_u" = 'https://p.test/watch?vcloud=v1' ] || _fail "worker URL fallback: $_u"

# 2. a group token from the API is encoded before it reaches /hapi/g.
: > "$LOG"
hicine_token_url 'hapi:g&x:-' "$tmpfile4" || true
grep -F '/hapi/g?k=g%26x' "$LOG" >/dev/null \
    || _fail "group token not encoded: $(tr '\n' ' ' < "$LOG")"

# 3. garbage menu output must not become jq .[-1] (the last result).
printf '%s' '[{"title":"A"},{"title":"B"}]' > "$tmpfile"
menu() { printf '%s\n' "$MENU_OUT"; }
: > "$tmpfile2"
MENU_OUT='garbage'
select_item
[ "$?" = 2 ] && [ ! -s "$tmpfile2" ] || _fail "bad menu index selected: $(cat "$tmpfile2")"
MENU_OUT='2  Beta'
select_item || _fail "valid menu index rejected"
[ "$(jq -r '.title' "$tmpfile2")" = "B" ] || _fail "valid menu index picked wrong item"

# 4. a bad history pick must not fetch a title with an empty slug.
printf 'slug\tTitle\tmovie\n' > "$histfile"
picker() { _pick='garbage'; return 0; }
hicine_fetch() { printf '%s\n' "$1" >> "$tmp/called"; }
cmd_history
[ ! -e "$tmp/called" ] || _fail "bad history index still fetched: $(cat "$tmp/called")"

# 5. anidb_curl refuses a non-HTTP final positional before curl sees it.
: > "$LOG"
anidb_curl -w '\n%{http_code}' '--config=/etc/passwd'
[ "$?" = 1 ] && [ ! -s "$LOG" ] || _fail "anidb_curl passed a non-HTTP target to curl"

echo "PASS (5 checks)"
