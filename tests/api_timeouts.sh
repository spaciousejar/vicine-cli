#!/bin/sh
# Self-check: every direct hicine/catalogue/update fetch is bounded, and a
# dead host can no longer burn the whole --max-time on a stalled connect —
# every direct curl call carries the connect gate via $curl_to.
# provider_chain fires on curl FAILURE only, so an unbounded call hangs the
# whole interactive search forever instead of falling through to hianime
# ("Re: Zero" sat on "Searching:" for minutes behind a stalling API).
# Usage: sh tests/api_timeouts.sh

. "$(dirname "$0")/lib.sh"

SCRIPT="$(dirname "$0")/../vicine"

# 0. the gate itself is defined in the config block, next to curl_exe
grep -q 'curl_to="--connect-timeout 4"' "$SCRIPT" \
    || _fail "no connect gate: a dead host burns the whole --max-time before failing"

# 1. catalogue fetches (trending/recent/browse/history) are bounded
grep -q '\$curl_exe \$curl_to -sf --max-time 20 -e "\${HICINE_BASE}/"' "$SCRIPT" \
    || _fail "hicine_get() has no --max-time; a stalled endpoint hangs the catalogue menus forever"

# 2. search uses the bounded, non-dying getter so the fallback can trigger
grep -q 'hicine_get "/hapi/search' "$SCRIPT" \
    || _fail "cmd_search must use bounded hicine_get; hicine_fetch dies before the fallback"

# 3. the self-update fetch is bounded
grep -q '\$curl_exe \$curl_to -sfL --max-time 20 "\$_repo"' "$SCRIPT" \
    || _fail "update_script's fetch has no --max-time; a dead raw.githubusercontent hangs -U forever"

# 4. every DIRECT curl call (not a wrapper like anidb_curl) carries the gate;
#    wrapper sites resolved via "$@" count once inside the wrapper itself
for _line in $(grep -n 'curl -\|\$curl_exe -' "$SCRIPT" | cut -d: -f1); do
    _line_text=$(sed -n "${_line}p" "$SCRIPT")
    case "$_line_text" in
        *curl_to*|*curl_exe=*|*anidb_curl*|*provider_curl*) ;;
        *) _fail "curl call without the connect gate at line ${_line}: ${_line_text}" ;;
    esac
done

# 5. downloads are bounded too: infinite fragment retries or an unbounded
#    ffmpeg/curl fallback can hold a download open until the user kills it
grep -q -- '--fragment-retries 5 --socket-timeout 30' "$SCRIPT" \
    || _fail "yt-dlp has no finite retry/socket timeout; a stalled CDN can hang -d/-D forever"
! grep -q -- '--fragment-retries infinite' "$SCRIPT" \
    || _fail "yt-dlp still retries fragments with no limit"
grep -q -- '-rw_timeout 60000000' "$SCRIPT" \
    || _fail "ffmpeg fallback has no I/O stall timeout"
grep -q -- '--speed-time 60 --speed-limit 1024' "$SCRIPT" \
    || _fail "curl fallback has no stall detector"

# 6. the PowerShell port carries the same download limits
PSCRIPT="$(dirname "$0")/../vicine.ps1"
grep -q "'--fragment-retries', '5', '--socket-timeout', '30'" "$PSCRIPT" \
    || _fail "PowerShell yt-dlp has no finite retry/socket timeout"
! grep -q "'--fragment-retries', 'infinite'" "$PSCRIPT" \
    || _fail "PowerShell yt-dlp still retries fragments with no limit"
grep -q "'--speed-time', '60', '--speed-limit', '1024'" "$PSCRIPT" \
    || _fail "PowerShell curl fallback has no stall detector"
! grep -q "'--max-time', '120'" "$PSCRIPT" \
    || _fail "PowerShell curl fallback still caps a steady download at 120s"

echo "PASS (13 checks)"
