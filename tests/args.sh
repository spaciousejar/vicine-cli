#!/bin/sh
# Self-check for command-line validation in vicine: value-taking flags must
# reject a missing operand, and -n must be a non-negative integer. Both die
# during argument parsing, before any network access.
# Usage: sh tests/args.sh   (override the target with VICINE="bash ../vicine")
# so the shell matrix can exercise the real script under bash/dash.

. "$(dirname "$0")/lib.sh"

VICINE="${VICINE:-"$(dirname "$0")/../vicine"}"

# runs a broken invocation; returns via _out/_rc
check() { # $1 = args, $2 = expected message fragment
    _out="$($VICINE $1 2>&1)"; _rc=$?
    [ "$_rc" -ne 0 ] || _fail "'vicine $1' should exit non-zero"
    printf '%s\n' "$_out" | grep -qF -e "$2" || _fail "'vicine $1' should say \"$2\", got: $_out"
}

check "-q"            "Missing value for -q/--quality"
check "-p"            "Missing value for -p/--player"
check "-e"            "Missing value for -e/--episode"
check "-n"            "Missing value for -n/--select-nth"
check "--download-dir" "Missing value for --download-dir"
check "-n abc"        "--select-nth must be a non-negative integer"

# a genuinely valid parse must NOT trip any of these (helps catch a
# validation that fires on normal use)
$VICINE -h >/dev/null 2>&1 || _fail "'vicine -h' should exit 0"

# -V/-h and info mode must not die on missing network/player tools: build a
# PATH with core utilities but no curl, mpv, vlc, or fzf
_tmp="$(mktemp -d "${TMPDIR:-/tmp}/vicine-args.XXXXXX")"
trap 'rm -rf "$_tmp"' EXIT
_fake="$_tmp/bin"; mkdir -p "$_fake" "$_tmp/home"
for _c in awk base64 basename bash cat chmod cksum cut dash date dirname grep head jq mkdir mktemp mv od rm sed sh sleep sort tail tr uname wc; do
    _src=$(command -v "$_c" 2>/dev/null || true)
    [ -n "$_src" ] && ln -s "$_src" "$_fake/$_c"
done
PATH="$_fake" HOME="$_tmp/home" $VICINE -V >/dev/null 2>&1 \
    || _fail "'vicine -V' died without curl in PATH"

printf '#!/bin/sh\nexit 22\n' > "$_fake/curl"; chmod 755 "$_fake/curl"
_out=$(PATH="$_fake" HOME="$_tmp/home" $VICINE -i -n 0 batman 2>&1)
printf '%s\n' "$_out" | grep -qF "Search failed" \
    || _fail "'vicine -i -n 0' should reach the search (fake curl fails), got: $_out"
case "$_out" in
    *"No player found"*) _fail "'vicine -i -n 0' blocked on a missing player: $_out" ;;
esac

echo "PASS (10 checks)"
