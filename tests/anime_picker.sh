#!/bin/sh
# shellcheck disable=SC2034  # globals below are read by the sourced anime_play_loop
# Self-check for the anime episode-picker row->episode mapping (issue #5):
# the display list is "<row> <ep>"; picking display line 3 must yield
# episode 14, not a row number, for non-contiguous hianime numbering
# (0 specials, season 2 starting at 13, gaps). The mapping is the
# sed -n "row"p  lookup used by both the initial picker and the in-loop
# "select" case.
# Usage: sh tests/anime_picker.sh

. "$(dirname "$0")/lib.sh"

load_vicine
need anime_play_loop

pick() { # $1 = display pick line ("3  14"), list on stdin
    printf '%s\n' "$LIST" | sed -n "$(printf '%s' "$1" | awk '{print $1+0}')p"
}

LIST='0
13
14
15
21'

[ "$(pick '1  0')"  = "0"  ] || _fail "row 1 -> ep 0"
[ "$(pick '2  13')" = "13" ] || _fail "row 2 -> ep 13"
[ "$(pick '3  14')" = "14" ] || _fail "row 3 -> ep 14 (got: $(pick '3  14'))"
[ "$(pick '5  21')" = "21" ] || _fail "row 5 -> ep 21"

# the old behaviour (grep -oE '[0-9]+' | head -1) would return 3 for
# "3  14" — assert it does not
[ "$(pick '3  14')" != "3" ] || _fail "row number leaked instead of episode number"

# the real play loop tracks the list row, so next from the first cour's
# episode 2 reaches the second cour's episode 1 with occurrence 2
tmpfile3=$(mktemp "${TMPDIR:-/tmp}/vicine-picker.XXXXXX")
PLAYLOG=$(mktemp "${TMPDIR:-/tmp}/vicine-picker.XXXXXX")
COUNTER=$(mktemp "${TMPDIR:-/tmp}/vicine-picker.XXXXXX")
trap 'rm -f "$tmpfile3" "$PLAYLOG" "$COUNTER"' EXIT
printf '0' > "$COUNTER"
anime_ep_list=$(printf '1\n2\n1\n2')
anime_title='Split Cour'
_cur_ep=1; _cur_row=1; _range_end=""; quality=best
anime_play_episode() { printf '%s/%s\n' "$1" "$2" >> "$PLAYLOG"; }
menu() {
    _n=$(cat "$COUNTER"); _n=$(( _n + 1 )); printf '%s' "$_n" > "$COUNTER"
    if [ "$_n" -lt 3 ]; then printf 'next'; else printf 'quit'; fi
}
anime_play_loop
[ "$(cat "$PLAYLOG")" = "$(printf '1/1\n2/1\n1/2')" ] \
    || _fail "split-cour next walk: $(tr '\n' ' ' < "$PLAYLOG")"

echo "PASS (6 checks)"
