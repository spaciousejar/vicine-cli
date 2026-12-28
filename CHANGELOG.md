# Changelog

All notable changes to **vicine** are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.0.3] - 2026-12-28

- Harden vcloud stream resolution: URL-encode token params, validate token entries, and handle bad payloads without spinning.
- Cap season metadata fetch concurrency to 4 groups at a time.
- Fail closed on download/history lock errors; reject unknown `-b` collections; require `-n` when no interactive menu is available.
- Deduplicate media probe/sniff logic and record history for non-zip season archive downloads.

## [2.0.2] - 2026-12-28

- Switch the hicine backend base URL to `https://hicine.one` (`hicine.biz` no longer resolves).

## [2.0.1] - 2026-12-25

- Add release workflow, prebuilt binaries, and one-line install script
- Add Windows support (file locking, paths, null device, PATHEXT lookup)
- Improve latency: parallel season metadata fetch and faster vcloud poll
- Harden release/install flow (tag/version checks, locked downloads, locked history reads)

## [2.0.0] - 2026-12-19
### Added

- AUR packaging (`vicine` and `vicine-git`) and a tag-driven AUR publish
  workflow.

### Changed

- The repository is now the Rust implementation only. The POSIX `sh` script,
  the PowerShell port, the .NET launcher and their packaging and tests are
  removed.

### Fixed

- Search keeps titles made only of numbers ("1917"): a numbered query with no
  word tokens no longer filters every row out.
- Download exit codes reach the shell on every path: the anime play loop and
  `-c` return their last episode's code instead of 0.
- Parallel `-D` batches stop on a worker exit code >= 130, like the serial
  paths.
- Watch history uses a `flock` lock: no pid reuse, no stale lock to break, no
  race between waiters, and a failed lock now reports instead of claiming the
  row was saved.
- A bad `VICINE_CURL` value gives a clear error instead of a panic.
- The 32-byte stream sniff reads at most 64 bytes, so a server that ignores
  Range cannot load a whole movie into memory.
- Detached players ignore SIGHUP again (nohup semantics): closing the terminal
  no longer kills mpv.
- The player check validates the exact program (a full path works off PATH),
  and a failed spawn reports 127 instead of pretending playback started.
- Two vicine runs can no longer download the same episode at once: a
  per-episode `flock` serializes them, and the second run skips the finished
  file.
- Cancelling (`ESC`) the `-D` quality or season menu cancels the run instead of
  downloading everything.
- `-i -c` shows anime history entries instead of playing them, and
  `play_season_zip` returns the player's code and records history only on
  success.
- The update message names the real crate path (`cargo install --path .`).
- New tests: the ZokoAnime decoder against a known plaintext, the download
  path guard against `..`, numeric-only ranking, a lock exclusion test, the
  media sniff, menu cancel versus empty pick, a failed episode resolution and
  the mpv argument list.
- CI runs `cargo fmt --check` and `cargo clippy -D warnings`, and a macOS job.
- A `-D` episode that cannot be resolved now counts as failed, so a bulk run
  with missing episodes exits non-zero.
- `-d` on anime stops after the download (or range), like the hicine path.
- Season lists are read from the seasons the provider reports, not from
  `1..max`, so a broken season number cannot hang the tool.
- A non-HTTP gateway value from the stream endpoint is refused before curl
  runs, and a saved HLS playlist is no longer accepted as a finished episode.
- The anime title in the "Fetching episodes" line goes through `hdec` like
  every other provider title.
- `-C` takes the history lock, so a download finishing at the same time cannot
  write the cleared rows back.
- Season texts are fetched four at a time instead of one by one.
- The per-episode download lock waits for a live download instead of giving up
  after 60 s, keys on the canonical path, and prunes month-old lock files.
- `-D -n N` with a piped stdin no longer requires a menu program it never
  opens, and the anime range prompt rejects a reversed range.
- README documents the environment variables.
- Cleanups: the movie flow, the anime gap fill and the batch download loop are
  separate functions now; the unreachable `NoResults` arm and a redundant
  clone are gone; comments no longer cite the removed shell script.

## [1.9.3] - 2026-12-07
### Fixed

- The Scoop manifest depends on `pwsh` and downloads `vicine.ps1` from the
  release tag. The pinned hash then matches the bytes the user gets.
- Release automation stops on an empty tarball hash, pins the tagged PowerShell
  script, and checks that `package.json` matches the release tag before npm
  publish.
- Release verification checks the PowerShell version and the Scoop URL.
- Downloads use finite fragment retries and I/O stall timeouts, so a stalled
  CDN cannot hold a download open until the user interrupts it.
- A failed watch-history write now warns and returns an error instead of
  claiming the position was saved.
- The installer bounds its fetch and works as root on systems without `sudo`.
- Windows playback works again: the player name, `-d` for anime and series,
  waiting between episodes in a play range, and watch history saved on play.
  Windows search uses the live hicine fields and drops low-confidence
  matches like POSIX.
- `vicine -C` on Windows now asks for confirmation before deleting watch
  history, matching POSIX.
- POSIX guards stream URLs from the hicine token chain as HTTP(S) before
  curl probes them, and error pages starting with `<!doctype` are no longer
  saved as downloaded media.
- Split-cour anime resolves the stream for the right run of a repeated
  episode number, `-D` downloads whole-season archive seasons instead of
  reporting 0 episodes, and resume warns and picks an available episode when
  the saved one is gone.
- `-h`, `-V`, and non-interactive info runs no longer fail on missing curl,
  player, or menu programs they do not use.

## [1.9.2] - 2026-11-30
### Added

- Windows native support. `vicine.ps1` is a PowerShell 7.7.0 port with the
  same flags and flows as the POSIX script. Scoop installs the port with a
  `vicine.cmd` shim and the `powershell` dependency. Pester suites and Windows
  CI check the port.

### Fixed

- Dynamic Hicine and provider query values are percent-encoded before use, so
  characters such as `&` or `#` cannot change a request's query structure.
- Interactive and watch-history selections validate the parsed row index
  before using it. Malformed menu output can no longer select the last result
  or build an empty history lookup.
- Anime API fetches reject non-HTTP targets, and every direct curl call uses
  the shared `$curl_exe` setting. `tests/input_validation.sh` pins the guards.

## [1.9.1] - 2026-11-26
### Changed

- Search now treats nonsense or low-confidence queries as no confident match
  instead of selecting an unrelated popular title. Info mode reports provider
  misses clearly and exits non-zero on search/provider failure.

### Added

- README now documents a verified install path and a Trust & safety section
  covering remote-script execution, provider-data limits, and search confidence.

## [1.9.0] - 2026-11-25
### Added

- Termux (Android) support. Termux reports `uname -s` as Linux, so vicine
  treated it as a desktop: temp files went to `/tmp`, which does not exist
  there, and the player default was `mpv`, whose Android build renders
  nothing without Termux:X11. Temp files now follow `$TMPDIR`, the default
  player is `termux-open-url` (an Android player, with a warning when the
  stream needs a `Referer` header an intent cannot carry), downloads default
  to `~/storage/downloads/Vicine` after `termux-setup-storage`, and
  `install.sh` uses `pkg` (plus the `x11` repo for `mpv`) with no `sudo`,
  installing into `$PREFIX/bin`. `tests/termux.sh` pins all of it.

### Changed

- Hicine uses the public `/hapi` endpoints; catalog, browse, search, and
  source resolution follow the current API shape and fail with clear errors
  instead of silent empty results.
- GitHub Actions workflows pin actions by SHA, add explicit permissions where
  needed, and harden workflow inputs.

### Removed

- Ubuntu PPA distribution and its `ppa.yml` workflow; `debian/` packaging and
  the Launchpad git mirror went with it. [verify-channels] now checks six
  channels (npm, GitHub Release, AUR, Homebrew tap, Scoop bucket, Nix flake).

### Fixed

- Search and download runs no longer mask failure exit codes. A dead API
  behind a `-d`/`-D` run (or behind the `-D -A` anime fallback) used to exit
  0 and look like success to any script wrapping vicine; the failure rc now
  propagates to the shell. Interactive play and plain browsing keep exiting
  0. `tests/exit_codes.sh` pins the paths.
- The watch-history lock is now a file carrying the holder's pid, acquired
  with an atomic `ln` (the pid exists before the lock path does), so a
  waiter can no longer break a live holder that had not written its pid yet.
  A dead pid still releases the lock; pre-version directories and pid files
  left behind by killed runs are inspected and cleared the same way. On
  filesystems that reject hard links (such as Termux), vicine falls back to
  a mkdir lock. `tests/history.sh` covers the lock shapes and the 8-writer
  race.
- Termux behavior is verified on a phone: temp files stage under `$TMPDIR`,
  `is_termux` detection is consistent, install target tests clear ambient
  Termux env, and Termux self-checks cover the real device path.
- AniDB search results decode `&amp;` (last in the existing HTML-entity
  chain, after `&#39;`/`&quot;`), so titles containing an ampersand no
  longer show the raw entity.

## [1.7.7] - 2026-11-01
### Added

- Direct-file downloads use aria2c when it is installed: yt-dlp's built-in
  downloader fetches a direct URL on one connection, while `--downloader aria2c`
  splits it into 16 range requests and forwards the referer/cookie headers.
  `-N 16` already parallelises HLS/DASH, so playlists keep the native fragment
  downloader — an external downloader would run once per fragment there.
  `tests/aria2c.sh` covers all three branches on a stub yt-dlp.

### Changed

- Every direct curl call now carries a 4-second connect gate (`$curl_to`).
  A dead host previously burned its whole `--max-time` (10–30 s) on a stalled
  connect: search, the source walk, the dead-link probe and the update check
  all sit on it. The transfer budget is unchanged after connect.
- The two per-candidate probes lost time in the source walk: the 32-byte
  body sniff and the dead-link range probe went from `--max-time 20` to
  `--max-time 10` (a candidate that cannot serve 32 bytes in 10 s is walked
  past either way), so a five-dead-variant title is ~30 s worst case instead
  of ~40 s per candidate.

## [1.7.6] - 2026-11-01
### Fixed

- `parse_episodes()` resolves providers that pack the whole link tuple
  (`empty,empty,https://host/ID,empty,720p`) into the `vcloud` field. The old
  check skipped any line reading `vcloud=empty`, which silently dropped a
  real address embedded in the packed value; those episodes now resolve by
  rebuilding the worker URL around the address token, and only a tuple with
  no address at all is treated as a dead stub.
  `tests/portability.sh` covers the packed form.

- `-i` on a series prints one episode-count row per season. The season text
  is multi-line, so `read -r` split it and printed one row per episode line;
  the count now reads each season with a single `jq` call.

- An episode whose provider does not report a size no longer prints a
  dangling `"Episode 1 (1080p, )"`; the size only renders when present.

- The verify-channels probe retries a dropped fetch once before marking a
  channel stale, so one transient network error no longer fails a release
  verification run.

## [1.7.5] - 2026-10-30
### Fixed

- `-s "spider man"` now finds "Spider-Man", and `-s "super man"` finds
  "Superman". Server-1 matches titles literally, so a spaced query came back
  empty and fell through to anime. `cmd_search()` now retries the miss with the
  whitespace runs joined by hyphens, then dropped entirely, before giving up.
  `tests/search_retry.sh` covers both.

- `-D` reports failed episodes and exits non-zero. A series batch used to exit
  0 with episodes missing: every worker's status went to the last one reaped.
  The parallel and serial paths both count failures now, print
  `N episode(s) failed.`, and return 1. A gap retry that repairs an episode
  clears its count. `tests/dl_all.sh` covers the contract.
- The history row names the last episode that actually landed. Parallel
  workers finish out of order, so the row could record an episode that failed
  while a later one succeeded.
- Two `-D` runs no longer lose a history row. `update_history()` takes its
  lock with `mkdir`, which is atomic, and breaks a lock left behind by a
  killed run instead of waiting for it forever. `tests/history.sh` covers
  both.
- `-D` on a movie records it in history, as the series path already did.
- The movie picker tries at most three sources and prints
  `Trying next source...` before the second probe. A bucket full of dead links
  used to stall a scheduled run with no output.
- `vicine` with no player installed now says `No player found. Install mpv or
  vlc, or set VICINE_PLAYER.` The old check ran `dep_ch` on an empty name.
- `VICINE_DL_JOBS` is capped at 16 with a warning. A value such as `1000`
  used to start 1000 workers.
- `install.sh` refuses an unknown flag or a relative path with `usage:` and
  exit 2. `./install.sh --foo` used to create a `--foo` directory in the
  current directory and install nothing. `tests/install_args.sh` covers it.

### Changed

- The PPA wait gate polls published amd64 binaries, not sources: a source
  upload is not an installable package. `scripts/verify-channels.sh` reads
  the same series list from `ppa.yml` and checks
  `main/binary-amd64/Packages.gz`, so it sees what `apt` sees.
- The release check compares the version in `vicine` and `package.json` too,
  so a tag cannot ship a script that still reports the previous version.
- The 24 self-checks share `tests/lib.sh` (`_fail`, `load_vicine`, `need`).

## [1.7.4] - 2026-10-29
### Security

- Provider text no longer reaches a `sed` program. `resolve_stream_url()` parsed
  the `/api/links` token map by interpolating the provider's key name into a
  double-quoted `sed` script, and GNU sed's `e` command runs its argument. A key
  shaped `x/;e :;/;e <cmd>;#` therefore ran shell commands as the invoking user,
  with stdout captured into the `/go` request. The token map is parsed with `jq`
  now (already a dependency) and the key is accepted only if it is
  `[A-Za-z0-9_.-]`. `tests/provider_input.sh` covers it.
- Non-HTTP URLs are refused before curl sees them. One `is_http_url()` check now
  guards the stream resolver, the `/go` `Location` value, and the embed curl
  call, so a provider value of `--config=FILE` can no longer be read as a curl
  option and disclose local files.
- `VICINE_UPDATE_URL` can no longer climb out of the project directory. The
  prefix check stays, and the path after `…/vicine-cli/` may not contain `..` or
  `%`; curl normalises `..` after the check, so the old match fetched any
  repository on the host and executed it after an `sh -n` check.
- Remote titles can no longer rewrite the terminal or the prompt. `hdec()` drops
  control bytes as every title and header passes through it (colours, tabs and
  newlines survive), and the download confirmations pass the titles as `printf`
  arguments instead of building the format string from them.
- `VICINE_PLAYER` is quoted at every exec site and must name one program. A value
  such as `mpv --script=…` used to pass the `*mpv*` match and then run both
  words. Players that need fixed flags now need a wrapper script.
- History slugs are filtered to `[A-Za-z0-9_-]` on write and on read, so an
  older history file is covered too, and no control byte reaches the resume API
  path.
- `--uninstall` and `-C` ask first and default to no. Enter, any other answer, or
  no terminal at all cancels instead of deleting the script or the watch history.


## [1.7.3] - 2026-10-22
### Fixed

- macOS parsing: the link and episode parsers leaned on `rev`. Stock macOS
  has no `rev`, and the installer's dependency list does not pull coreutils
  in. Every anime quality and every link size and description came out
  empty on a Mac. The chains are sed-only now. They are byte-identical on
  GNU, and they return the same values on every platform.
  `tests/portability.sh` keeps util-linux and GNU-only commands out of the
  script.
- The anime decoder read the XOR key's byte list straight from `od`. macOS
  `od` pads its line with trailing blanks, and the padded list gave the key
  cycle one byte too many. Every byte after the first cycle then decoded to
  garbage, so no episode link resolved on a Mac.

### Added

- `scripts/verify-channels.sh` probes what every distribution channel
  actually serves (npm, GitHub Release, AUR, Homebrew tap, Scoop bucket, Nix
  flake, the Ubuntu PPA). It fails when one channel does not serve the
  release. CI runs it on every tag (`verify-channels.yml`). The PPA
  published nothing for months behind a green workflow. This is the check
  that catches it.
- `tests/live.sh` is a network smoke test. It searches the real hicine and
  hianime APIs and checks that the rows still parse. It runs daily in CI
  (`live.yml`). A provider that changed its payload then shows up there
  instead of in a user's search.
- macOS runs the self-checks in CI now (`ubuntu-latest` and `macos-latest`).
  Its userland is BSD. The `rev` breakage above stayed unnoticed for months
  because CI was Linux-only.

### Changed

- The PPA workflow uploads per series (noble, resolute). It prints the
  signing key fingerprint. It waits for Launchpad to publish the source
  before it calls the job a success. A rejected upload is red now, not
  silent.
- `install.sh` and the suites use `mktemp` with a template. BSD `mktemp`
  requires one. The bare form broke the one-liner installer on macOS.
- The README, RELEASE.md, CONTRIBUTING.md and hacking.md now say what
  actually works on Ubuntu. The PPA is uploaded by CI and can be absent.
  The docs also show how to check a channel yourself.

## [1.7.2] - 2026-10-21

### Fixed

- `VICINE_DL_JOBS`, `--page` and `--limit` weren't validated. A bad
  `VICINE_DL_JOBS` printed "integer expression expected" per queued
  episode and silently degraded `-D` to serial runs, and `--page`/
  `--limit` went straight into the browse URL unchecked. All three are
  checked at startup now; non-numeric values die with the flag named.

- `vicine -c` bypassed `picker` and called the fzf menu directly, so a
  piped or `-n`-driven run died on "inappropriate ioctl" and exited 0
  having resumed nothing. It now goes through `picker` like every other
  list: non-interactive runs auto-pick the listed entry instead of
  failing silently.

- A title living beyond hianime's first search page read as "No results
  found." An empty page-1 parse that isn't a soft block is now retried
  once at `&page=2` (`anidb_search`).

- The IINA fastpath used `pgrep -f "IINA"`, which matches any command
  line containing that string (a video literally named *IINA-something*
  playing in mpv, for one). It matches the real player processes now
  (`pgrep -x IINA` or `pgrep -x iina-cli`).

- A mid-write kill between the history stage file's mktemp and its final
  `mv` left `history.tmp.*` litter forever. The stage file is now
  tracked (`_hist_stage`) and removed by `cleanup` on exit — ours only,
  so a concurrently running copy's stage file is never touched.

### Changed

- `-t`/`-r` share one `cmd_catalog` body — they differed only in the API
  root; the picked item reaches the same info/`-D`/prompt downstream.
- The season-quality extraction chain is a shared `qualities_of` helper
  (was the same five-pipe sed chain inlined twice).
- The four parallel-drain blocks are one `drain_jobs` helper. The
  interrupt contract (per-PID wait, `_drain_rc` ≥ 130 recorded) is
  pinned by `tests/drain.sh`; `update_script`'s replace-or-refuse
  contract is pinned by `tests/self_update.sh` (8 checks).

## [1.7.1] - 2026-10-21

### Fixed

- A hianime soft block read as an empty search. Its challenge shell is a
  big HTML page at HTTP 200 with no `/watch/` links, and a 403/429 page
  likewise parsed to zero rows — both died as "No results found."
  `anidb_search` now probes the status (403/429 named) and, after an
  otherwise-empty parse, says "bot-challenging us — wait a bit and
  retry." instead of claiming the show doesn't exist.

- Slow hicine endpoint no longer hangs the search: `api_fetch` and
  `cmd_search`'s curl had no `--max-time`, so a stalled API sat on
  "Searching:" forever and `provider_chain` (which triggers on curl
  failure) never fired. Bounded at 20s now; the fallback runs instead.
  Same for `vicine -U`'s update fetch. Pinned by `tests/api_timeouts.sh`.

- `vicine -U` failed with a bare mktemp "Permission denied" when the
  installed script isn't writable (e.g. a /usr/bin AUR install), after
  spending the update fetch. It now checks writability up front and says
  to update through the package manager instead.

- The results picker (search/trending/recent/browse) showed the year
  twice: API titles arrive as "Seriously Single (2020)" and the row
  appended a "(…)" from the item's date field, which is an upload
  timestamp — for this title the row read "Seriously Single (2020)
  [movie] (2026)", and no-year titles got a wrong year too. The year
  now shows only when the title itself carries it.

## [1.7.0] - 2026-10-17

### Removed

- The TMDB fallback provider. Titles that neither hicine nor hianime carry
  no longer look themselves up on TMDB (scraped or via `TMDB_API_KEY`) nor
  play through the videasy source API; the fallback chain is now
  hicine → hianime only. `--tmdb ID`, `VICINE_TMDB_ID` and `TMDB_API_KEY`
  are gone with it, and `tests/tmdb.sh` was dropped.

### Fixed

- Movie play no longer dies on a dead best-quality source. `pick_movie_url`
  picked one variant blind, so -q best played Loving (2016)'s 1080p into an
  mpv 404 while the 720p/480p buckets were alive. The play (and replay/
  change-quality) path now walks the candidates — requested quality first,
  then the rest by resolution — resolving and body-sniffing each until one
  serves actual media (HTML pages at 200, JSON, and 404 page bodies are
  rejected the way `_stage_ok` rejects them for downloads). `-D` movie
  downloads walk the same ladder instead of failing the whole run; the
  blind pick (`pick_movie_url`, `movie_best_url`, `movie_quality_url`) is
  deleted. Pinned by `tests/movie_links.sh`.
- `-d` with an episode range or multi-select (`-e 3-5`, or picking several
  episodes in the fzf menu) downloaded only the first covered episode: the
  download branch returned before the range auto-advance ran. It now walks
  the range the same way the play path does — next existing episode, stops
  at the last one, continues past a failed download — and a new
  `tests/dl_range.sh` pins it.
- A series episode range (`vicine -e 3-5 "show"`) died with "Episode 3 not
  found." even though the episode existed. The endpoint check ran `grep -qx`
  over the raw season rows (`ep\turl\tqual\tsize`), which can never match a
  bare number; it now narrows to the episode-number column first. A reversed
  range (`-e 3-2`) now dies loudly instead of playing from 3 to the season
  end — the same guard the anime flow now has.
- `-D` combined with `-t`, `-r` or `-b` silently downloaded nothing: the
  download-all body was inline in the `download_all` case and unreachable
  from the other entry points. It is now a shared `download_all_item()`,
  called by search, trending, recent and browse, and returns instead of
  exiting mid-flow.
- `-D`'s hianime gap-retry no longer runs when a season shipped no
  per-episode rows: a `.season_zip`-only season built one blank row, checked
  a bogus `S1E00`, and could fire a spurious retry.
- The test suites are shellcheck-clean at warning level again (SC2319
  `[ $?` after a condition in `tests/picker.sh` printed the test's status,
  not the subshell's; SC2034/SC2154 false positives are pinned inline where
  the variables are consumed by the sourced library).

## [1.6.0] - 2026-10-13

### Security

- Remote provider text can no longer reach the player or downloader as a bare
  positional argument. A `--`-prefixed "URL" from the API was parsed as an
  option — `mpv --script=` executes Lua, `yt-dlp --exec=` runs a shell command
  — and the dead-link probe did not stop it because it only runs for http(s)
  URLs. Stream URLs are now checked before use, and only an http(s) URL or the
  script's own local manifest is accepted (#40).
- A hostile title can no longer escape `download_dir` by one path segment.
  `sanitize` strips `/` but keeps `.`, so a title of `..` survived it and the
  unsanitised `dirname` was then `mkdir -p`'d (#43).
- `vicine -U` refuses an update source outside
  `raw.githubusercontent.com/spaciousejar/vicine-cli`, so `VICINE_UPDATE_URL`
  can no longer be used to install arbitrary code, and stages the payload
  through `mktemp` instead of a predictable `$0.tmp.$$` (#44).
- `umask 077` before anything is created: watch history was `0644` in a `0755`
  directory, and every derived `/tmp` path was a world-readable truncating
  open on a world-visible name (#46).
- A title containing a newline or tab can no longer forge a history row whose
  season field reaches a jq program; the season read back from history is
  digits-checked (#50).
- History dedup compares slugs as strings. `awk`'s numeric compare made slug
  `005` delete the row for `5` (#48).
- `.gitignore` covers the zxc session cookie jar, `.freebuff` and
  `.playwright-mcp`; `git add -A` was publishing a `0644` cookie jar holding
  `cf_clearance` (#47).

### Fixed

- `-e N--1` (episode N to the last) dropped episode N and could pull in
  episodes *below* it. The start bound was parsed with `%` instead of `%%`, so
  `10--1` yielded `10-`, which awk compares as a string — `"2" > "10-"` is
  true, so episode 2 came back in the range. An existing test asserted the
  broken answer (`-e 4--1` → `5`) and so passed by accident (#54-era sweep).

- `prompt_action` (234 lines) now delegates the whole-season-archive path to
  a `play_season_zip` function with a 0/1 "handled / nothing to play"
  contract, taking it to 166 lines. The extracted behaviour is pinned by a new
  `tests/season_zip.sh`, including the quality-first candidate ordering and
  the stale-URL fallback that ordering exists for.

- The suites now source the real script (`VICINE_LIB=1 vicine`) instead of
  `eval`-ing functions sed-extracted from it, and a new `series_select.sh`
  covers the series/episode narrowing that `prompt_action` — the largest
  function in the file — had never exercised.

- `-D` no longer reports the rest of a season "unavailable". The next
  episode's resolve was backgrounded with its PID discarded, so a fast
  `do_download` — an "Already exists" hit, a 401/403 probe failure, a rejected
  error page — read an empty prefetch and cascaded for the whole season while
  still exiting 0. This hit re-runs of `-D` after an interrupted download,
  the gap-fill case the docs advertise (#41).
- `-D` on a series now records watch history. `_slug` was only ever assigned
  in `prompt_action`, which `-D` can never reach, so `update_history` bailed
  and the title never appeared under `-c` (#42).
- `change_season` and `change_quality` use the last episode number rather than
  the episode count for `_ep_total`, and `change_season` starts at the season's
  first episode instead of hardcoding 1 — both silently broke absolute-numbered
  or gapped seasons. Unfixed half of #28 (#49).
- `stat -c%s` replaced with `wc -c` in the yt-dlp `.part` recovery. BSD/macOS
  `stat` has no `-c`, so the test errored, the recovery never ran, and the
  finished file was deleted (#45).
- A bare subcommand word is always a command, so `-i anime naruto` uses the
  anime provider instead of searching for the literal words; `-i -D` now
  downloads as the flag-order comment claimed (#51).
- `--exit-after-play` after a whole-season ZIP play returns the player's exit
  code. `$?` referred to the `[` test, so it always exited 0 (SC2319, #39).
- ShellCheck `warning`+ is enforced in CI, plus suites for the new download
  guards and the `-D` prefetch scheduling (#39, #53).
- `-A -D` on an anime split into two cours silently skipped the whole second
  one. hianime lists the episode numbers twice under different internal ids and
  `anidb_episodes` dedups the whole row, so both survived; every destination
  was a hardcoded `season-1/S1E##`, so the second copy of each number hit
  `dl_find` and printed "Already exists". The list is now tagged with which
  run of a number each row is and that picks the season folder.
- Watch history no longer loses a row when two copies run at once. It staged
  through a fixed `$histfile.tmp`, so the second copy's `awk` truncation
  erased the first one's new row before its `mv` — measured at 1 row kept out
  of 2. Staging goes through `mktemp` now.
- A query containing a regex metacharacter no longer breaks mirror search.
  `mirror_words_regex` fed the raw word to `grep -E`, so `vicine -z "a(b"`
  printed `grep: Unmatched ( or \(` and reported "No results on the mirror
  sites". `-z HOST` matched with a pattern too, where `*` silently narrowed
  the search to one host and `vegamovies|rogmovies` dropped a host that was
  never named; both are literal compares now.
- The second mirror's domain was `rogmovies.best`, which no longer resolves —
  every hicine miss paid its fetch timeout for nothing. The live family domain
  is `rogmovies.one` (the same operator's site, advertised by vegamovies.gallery),
  and it speaks the identical nexdrive → fastdl → googleusercontent chain, so it
  is a drop-in replacement. Verified end-to-end through `mirror_search` →
  `mirror_links` → `mirror_resolve`.
- A piped or cron run now plays instead of silently doing nothing. The script
  defaults `--select-nth` to 0 when there is no TTY, but the mirror picker and
  the two episode pickers called the menu directly and ignored it: `fzf` failed
  with `inappropriate ioctl for device`, the empty result was read as "user
  cancelled", and the run **exited 0 having played nothing** — the worst outcome
  for a scripted `-D`. All three now go through `picker()`, which takes the
  nth row when `-n` is set, out-of-range dies with the index range instead of
  failing silently, and `-n 0` reaches playback on all three paths.
- `-e N-M` and the episode multi-select no longer stop early on a season with
  gaps. Range advance stepped to `_cur_ep + 1`, which lands on a number the
  season does not have (0-specials, absolute numbering); the lookup came back
  empty and the loop exited mid-range without a word. It walks to the next
  episode that exists, like the `next` menu item always did.
- A failed season-archive download no longer records watch history. It was the
  only download path that ignored `do_download`'s result, so `-c` offered to
  resume a file that was never written.
- `-z -D` on a mirror *season* is refused with an explanation instead of
  downloading one unlabelled episode and naming it after the whole season.
- Ctrl-C during a mirror search no longer strands its staging directory
  (~5 MB per host) in `/tmp`: `mirror_search` runs inside a `$( )` subshell the
  main EXIT trap cannot reach, so it now traps INT/TERM itself. The EXIT trap
  also covers `${tmpfile}.tmp`, which `cmd_browse` stages through.
- Two suites cover the last pure provider code: `tests/anime_plumbing.sh`
  (endpoint templates, `zoko_xor`, `anime_pick_quality`) and `tests/sanitize.sh`
  — `zoko_xor` is pinned to a known-plaintext fixture because a wrong key just
  yields an empty `_src` rather than an error (#53).
- Anime endpoint URLs are built with `${tmpl%"%s"}$value` instead of `printf`
  with the template as the format. The templates are hardcoded today, so this
  is not a live bug, but a `%` anywhere in one would become a format specifier
  the moment it gains an env override (#38).
- `install.sh` stages the new script next to the target and renames it instead
  of letting `install(1)` truncate the destination, which a `vicine` already
  playing in another terminal still has open.
- The monthly audit workflow now runs: it had no `actions/checkout`, so `gh`
  could not resolve the repository and the job failed with "not a git
  repository" on every scheduled run.
- `pkg-bump` now commits the `aur/PKGBUILD` it rewrites. The sed ran on the
  runner but the auto-commit's file list left it out, so the in-repo AUR pin
  would have gone stale and failed `release-verify` at the next release.
- The ShellCheck action is pinned to a release SHA instead of `@master`.
- `season_count` and `show_info` read every `season_N` of the selected item in
  one `jq` call instead of spawning up to twenty; the season menu, the numbered
  picker, the quality picker and the movie-URL pick are shared helpers instead
  of three near-copies each. The unreachable local-manifest branch in
  `do_download` is gone (`check_stream_url` refuses every non-http URL).
- New `tests/history.sh` covers the one file vicine writes between runs, which
  had no coverage: row write, dedup, numeric slugs, tab/newline flattening and
  the unique staging file.

### Changed

- Watch history is only recorded when the player actually succeeded (the anime
  and mirror paths; the hicine movie flow already did).
- Episode multi-select uses min/max of the picks. `fzf -m` prints in selection
  order, so picking ep 5 then ep 2 dropped the range and played only ep 5.
- The anime gap-fill scan accepts any completed container, not just `.mp4`, so
  a `.mkv` completion is no longer re-fetched on every `-D` run.
- `HUP` and `TERM` now exit 129 and 143 instead of 0.
- A collapsed dead branch in `cmd_search`'s server-1 fallback.

### Added

- A TMDB fallback provider, tried last: the title resolves to a TMDB id and the
  id to an HLS source, via `vidrack.created.app/api/sources/videasy`. Its
  catalogue is independent of hicine's and the mirrors', so it plays a title no
  mirror carries. No API key — `tmdb_search` reads TMDB's own search page,
  anchored on the result card (`href="/movie/<id>"><h2..><span>Title`) so the
  sidebar lists cannot match, and `tmdb_pick` ranks exact title above prefix
  rather than taking TMDB's first row (which returns *Bangalore Naatkal* for
  "bangalore days" and would play the wrong film). Setting `TMDB_API_KEY`
  switches the lookup to TMDB's official v3 API, removing the scrape and its
  rate-limit exposure; the key is read from the environment only, never a flag,
  so it stays out of shell history and `ps`. `--tmdb ID` (or
  `VICINE_TMDB_ID`) skips the lookup entirely. Sources rotate in and out, so an
  empty list is a normal result, not an error.
- `provider_chain` now knows whether anything actually started: `cmd_mirrors`
  and `cmd_anime` both exit 0 when they come back empty-handed, so a `||`
  chain stopped at anime and never reached the fallback. `play_url` sets a flag
  and the chain falls through to TMDB only when nothing was played.
  `cmd_anime` also stops calling `die` on an empty search when it is running as
  part of that chain — `die` exits the whole script, so an hianime miss skipped
  the TMDB provider entirely, which is the only situation the fallback exists
  for. As the `-A` entry point it is still a hard stop.
- `play_url` initialises its return code before branching, so the detached
  launches — the default playback path — no longer run `[: : integer
  expected` at the end of the function. Since the chain decides whether anything
  started from that value, every detached play looked like a miss and the run
  ended in "No results found" while mpv was actually playing.
- The TMDB lookup retries. Cloudflare resets the TLS handshake on a fraction of
  requests to `api.themoviedb.org` (measured 2 of 6 succeeding), and plain
  `curl --retry` does not retry those — it only covers transient HTTP errors.
  `--retry-all-errors` takes the same requests to 8 of 8.
- `-z` / `--mirrors` goes straight to the film mirrors, skipping hicine and
  hianime; `-z HOST` narrows to one — the full host or its first label, so
  `-z vegamovies` and `-z vegamovies.gallery` both work. An unrecognised word
  is left as query text, so `vicine -z dune` still searches the mirrors for
  "dune".
- Mirror fallbacks `vegamovies.gallery` and `rogmovies.one` — same operator,
  same `nexdrive.fit` → `fastdl.zip/embed` → googleusercontent gateway chain,
  and the same dead client-side search (`?s=` returns 200 with no results in
  the HTML). Two sibling sites were measured and dropped: `gokuhd.com`
  covered none of 8 sampled titles hicine lacks, and `xprimehub.pics` is an
  adult site that would otherwise surface in anyone's fallback results.
  Discovery goes through the sitemap index, which is parsed rather than counted
  because the post-sitemap count and naming differ per host and the first is
  sometimes `post-sitemap.xml` rather than `post-sitemap1.xml`. Both hosts
  together are ~25 sitemap fetches and ~5 MB, paid only after hicine has
  missed. Gateways vary — only some carry a fastdl embed, and the embed path
  is `/embed` or `/embed.php` depending on the page — so each is tried until
  one resolves.
- Fallback order is now hicine → the film mirrors → hianime, so a general
  query exhausts the film catalogues before reaching the anime-only one. `-A`
  still goes straight to anime.

### Removed

- The film-mirror provider (`vegamovies.gallery`, `rogmovies.one`) and `-z` /
  `--mirrors` with it — 258 lines plus the two suites that covered it. With
  both hosts gone the chain was left crawling ~25 sitemaps (~5 MB, ~12 s) on
  every hicine miss, only to report "No results on the mirror sites", while the
  TMDB provider that resolves those titles sat behind it. The chain is now
  hicine → hianime → TMDB.
- The popmovie provider (server-2). Its TMDB/vidsrc chain is gone along with
  `VICINE_PROVIDER=popmovie` and the dead `$tmpfile5` playlist temp. The `-D`
  retry of a failed hicine movie download goes with it; the fallback chain is
  now hicine → the film mirrors → hianime.
- The zxc (zxcstream/vidstuck) provider, its `zxc` subcommand, and the
  `$tmpfile6` DASH manifest temp.

## [1.5.2] - 2026-09-28

### Fixed

- Successful runs exit 0 instead of 1 (the final `&& exit 0` leaked 1 for
  non-download modes) (#24).
- Picking ESC exits quietly again — `$?` inside `if !` is always 0, so the
  #11 cancel path was dead code; rc is now captured before the negation
  (#27).
- `-D` no longer clobbers `-b`/`-t`/`-r`/`-c` modes; it only rewrites the
  bare-search case (#26).
- Non-Latin titles (Hindi, Japanese, ...) keep their script in filenames
  instead of collapsing to `.mp4` and false "Already exists"; degenerate
  all-hostile titles get a stable numeric name (#25).
- `VICINE_MENU` is respected on non-TTY runs (#30).
- Series play: next/previous step to existing episodes and the header uses
  the highest episode number, not the line count (#28); `-e N-M` validates
  the end of the range (#29).
- `change_quality` no longer lists `best` twice (series) and the movie
  picker lists the real variants (#31, #32).
- popmovie/pop_series episode selects re-validate the picked episode (#33).
- `hdec` decodes entities once and is applied at the picker, control menus,
  and history rows (#34).
- Dropped a dead guard in `select_item` (#35).

### Added

- `-D` series/anime downloads run one at a time by default so each episode
  shows yt-dlp's own progress bar (movies already did); parallel is opt-in
  via `VICINE_DL_JOBS`, where per-job bars are suppressed and a
  `[####------] done/total` ASCII tally is shown instead.
- The `-D` confirm is `[Y/n]`: Enter or `y` downloads, anything else cancels; empty or
  `y`/`Y` downloads.

## [1.5.1] - 2026-09-26

### Fixed

- The anime episode picker maps the display row back to the real episode
  number — non-contiguous hianime numbering (0-specials, season 2 starting
  at 13) no longer plays the wrong episode or misreports "not available"
  (#5).
- `_stage_ok` also rejects JSON and plain-text error bodies
  (`{"error":…}`, `Access denied`, `Not Found`, `Forbidden`) returned with
  a 200, not just HTML/XML pages (#23).

- Picker **cancel (ESC)** no longer triggers the server-2/server-3 fallback
  chain — a cancelled search exits quietly (issues #11).
- `-A -D` honours `-e N / N-M / -1` like the hicine `-D` path, and the
  `-D -e` confirm count matches what will actually download (#9, #10).
- Parallel bulk `-D` interrupts work under bash: workers are awaited by PID
  instead of dash-only bare `wait` (#12).
- `-d` downloads exit after saving — no playback menu, no misleading
  "Playing:" line (#8); downloaded titles are recorded in history.
- `episode_loop` waits only on the PID a player truly backgrounded — a stale
  `$!` is no longer awaited after foreground/`-d` runs (#16).
- popmovie `pop_m3u8`: absolute segment URIs no longer get a doubled
  `?token=?token=`, and `#EXT-X-KEY` rewrites keep the closing quote, fixing
  AES-128 streams (#6, #7).
- popmovie `pop_series` `-D` reads from a file, not a pipeline, so
  `--exit-after-play` / Ctrl-C terminate the run (#18).
- Season-ZIP labels from the API are flattened to one sanitised component —
  no path traversal out of the download dir (#14).
- `-p/-q/-e/-n/--download-dir/--page/--limit` reject a missing operand, and
  `-n` must be an integer (#19, #15).
- `tmpfile5` creation is BSD/macOS-safe (`mktemp` + rename) (#20).
- `-D` hianime gap-fill writes into the same hicine-named folder, so missing
  episodes actually land where the gap is (#21).
- Series `change_quality` lists the season's real qualities instead of a
  hardcoded 480p/720p/1080p/2160p (#22).

### Changed

- `yt-dlp` is now a first-class dependency in every package
  manifest (AUR depends, Homebrew, Scoop, Nix wraps it onto PATH,
  one-liner installer); `ffmpeg` stays the optional fallback.
- Internal dedup: `sanitize()` (was 6 inline copies), `menu_multi_flag`
  computed once, `is_series()` reuses `season_count()`.

## [1.5.0] - 2026-09-24

### Added

- Backup provider via `VICINE_PROVIDER=popmovie`: movies and series from
  the popmovie.online TMDB catalog, streams resolved through vidsrc.sh
  (ChaCha20-wasm decryption via node + per-host JWT stamping; playback
  pipes the stamped playlist through yt-dlp, no seeking). Use when hicine
  is down.

### Fixed

- `-D`/anime downloads fail fast on provider-side dead links: a dead signed
  URL (HTTP 403/404/410 from the CDN bucket) is now detected with a 1-byte
  probe before the full yt-dlp→ffmpeg→curl chain, printing one clear message
  per episode instead of a wall of errors.
- The anime `-A -D` download flow now saves episodes as `S1ENN.mp4` (matching
  the series `-D` naming) instead of `EpNN.mp4`, so `-A -D` on a partly
  downloaded title skips existing files and fetches only the missing episodes.
- Anime audio defaults to English dub; `--sub` (or
  `VICINE_ANIME_MODE=sub`) restores subtitled Japanese.
- `-D`/search now falls back automatically when hicine fails — popmovie
  (TMDB/vidsrc backup) first, then the hianime anime provider — so no
  `-A`/`VICINE_PROVIDER` flag needs to be typed for titles hicine lacks.
- `-D` on a movie whose hicine links are dead retries the same title via the
  popmovie backup instead of giving up.
- Parallel bulk downloads no longer print per-job progress bars (they stomped
  each other on one terminal line); single downloads keep the progress bar.
- `-D -e N` / `-e N-M` / `-e -1` now limit the downloaded episodes (it was
  silently ignored — the whole season downloaded anyway).
- Anime `-D` returns a non-zero exit code when an episode fails to download
  instead of reporting success.
- Backup-provider playback no longer breaks on titles containing apostrophes.
- `-D` on a search with no results exits cleanly instead of falling through
  to the download flow with a blank item (`integer expected` /
  `No downloadable links for ''`): the empty-search guard now checks content,
  not mere file existence.
- Movie quality selection matches the description only — a URL containing
  e.g. "720p" can no longer shadow a higher-quality line in `-q` movie
  play/download-all.
- The `-D` movie quality menu lists qualities from the descriptions, not
  the URLs.
- Anime masters with absolute variant URLs are now parsed like relative
  ones, so `-q` works there too (previously the `auto>` fallback ignored
  the chosen quality).

### Changed

- Movie `best` picks the highest-resolution link instead of the last
  listed one.
- Scoop manifest shims `vicine` through a Git-Bash wrapper (the raw POSIX
  script can't be executed directly by a scoop shim).
- Homebrew: IINA is a proper `cask` dependency again (the previous
  `[:cask, :recommended]` tag combo was invalid and broke dependency
  resolution); brew skips it when IINA is already installed.
- Scoop: manifest no longer hard-depends on `mpv` (it's in the `extras`
  bucket, not `main`), sets `extract_dir`, and the wrapper resolves the
  real Git Bash path (previously it wrote a literal `$dir` and called the
  WSL `bash` stub).

## [1.4.3] - 2026-09-21

### Added

- Contributor docs: contributing guidelines (CONTRIBUTING.md), a scraping
  hacking guide (hacking.md), a legal disclaimer (disclaimer.md), and
  GitHub issue templates (bug report / feature request).
- Packaging for more OSes, all pinned to the release by
  `.github/workflows/pkg-bump.yml`: Homebrew formula (macOS), Scoop
  manifest (Windows), and a Nix flake.
- Debian/Ubuntu packaging: `debian/` source package + a PPA upload
  workflow (`.github/workflows/ppa.yml`).
- AUR publishing is automated: publishing a GitHub Release bumps `pkgver`
  in `aur/PKGBUILD`, recomputes `sha256sums` and pushes to
  aur.archlinux.org (`.github/workflows/aur.yml`) — no manual AUR update.

## [1.4.2] - 2026-09-21

### Added

- `-D` on a movie downloads the chosen-quality file (same selection as `-d`).
- Interactive `-D`: the download picker now covers all three:
  - Series: quality menu + multi-select seasons.
  - Anime: quality menu + an episode-range prompt (e.g. `1-50`, empty = all).
  - Movies: quality menu.
  Non-TTY runs keep the old `-q`/all-seasons behavior.
- The `-D` quality selectors list only the qualities that are actually
  available for the item (union of episode/link variants), falling back to
  the standard list when they can't be determined.
- `-D` downloads run in parallel: `VICINE_DL_JOBS` (default 2) episodes
  download concurrently (a 4 × 2 s batch takes ~4 s instead of ~8 s). Both
  download loops were moved off pipeline-subshells so their `wait` and
  counters work in the current shell; quality menus share one
  `pick_quality_menu` helper and selects read their list via stdin redirection.
- Series episode URL resolution now runs inside the download workers too,
  overlapping the running downloads instead of serializing behind each
  batch's `wait` (resolution time is hidden behind the downloads).
- yt-dlp downloads run with `--no-warnings --quiet --progress`: only the
  progress bar and errors show — no more `[generic] Extracting URL / Falling
  back…` chatter in `-d` and `-D` output.

- Whole-season ZIP entries (`season_zip`): when a selected season has no
  per-episode data, vicine picks the quality variant, resolves the archive
  URL and downloads it (mpv can't stream zip containers). Verified live on
  the "Dark Netflix" entry.

### Changed

- Dead episode links are now handled honestly: URLs with an empty
  `vcloud=` token (API placeholders) fail resolution instead of passing
  through, `-D` skips them with "unavailable — skipped", and downloads are
  rejected when the fetched content is an HTML/XML page — no more 3 KB
  "mp4" files that pretend to be episodes.
- `-D` downloads are now organized into `download_dir/<Title>/season-N/`
  (series get their real seasons, anime land in `season-1` since hianime
  serves anime as one flat episode block, archives go under their season).
  Movies keep the flat layout.
- Downloads stage with a single `.part` level (yt-dlp writes to the final
  name, manages its own staging + resume; ffmpeg/curl stage through `.part`
  + atomic rename).

### Fixed

- Ctrl-C during a download now actually stops everything: an interrupted
  download tool (yt-dlp/ffmpeg/curl exit ≥ 130) no longer falls through to
  the next fallback downloader or on to the next episode — do_download
  returns the interrupt code, the `-D` loops exit with 130, "Interrupted." is
  printed, and partial files are cleaned.
- The "Already exists" fast-path now hints that the file may be a partial from
  an interrupted download (older versions wrote directly to the final name;
  a Ctrl-C at 0.5% on a 3.9 GB movie left a 21 MB "complete-looking" file
  that blocked re-downloads until deleted).
- The `-D` confirm prompt shows the number of seasons actually selected, not
  the series' total (picking one season no longer asks about all three).
- `-D -A` anime downloads send the `Referer` header like every other anime
  path does (`hls.1embed.buzz` is referer-gated) — previously the header was
  dropped and downloads could 403 on the manifest.
- Non-TTY `-D` runs no longer cancel at the confirm prompt: the y/N confirm
  is only asked on a real terminal, so piped/scripted runs keep the old
  auto-download behavior instead of silently doing nothing.
- Anime m3u8 variants without a `RESOLUTION=` line are no longer labelled
  with the previous variant's resolution (wrong `-q` match), and absolute
  variant URLs are no longer dropped from the quality list (the
  absolute-URL branch was previously unreachable). The variant parser was
  factored into `anime_variants()` and is covered by
  `tests/m3u8_variants.sh`.
- Parallel `-D` batches propagate a worker exit code ≥ 130 (interrupt)
  instead of continuing to spawn jobs.
- `-n N` out-of-range selection is rejected even when the search returns a
  single result (previously it silently played result 1).
- The one-liner installer aborts when the download fails or comes back empty
  (an empty file used to pass the syntax check and install a 0-byte
  binary).
- Whole-season ZIP downloads probe the resolved URL (1-byte range request),
  re-resolve up to 3 times, and fall back to the season's other quality
  variant (different workers URL, independent cache): a stale, expired signed
  URL on one variant (e.g. `Dark.S03.720p.zip`) no longer blocks the season —
  the sibling variant or a fresh resolution is tried first.

## [1.4.1] - 2026-09-20

### Changed

- Anime support now uses the HiAnime backend (`hianime.at`) instead of
  anidb.app, whose endpoints no longer resolve. Search, episode listing,
  and stream extraction were reworked against HiAnime's API; playback pulls
  the HLS stream from the ZokoAnime embed (XOR-obfuscated player config,
  decoded in-shell with no extra dependencies).
- CDN streams are referer-gated — the player/downloader now send a
  Referer header (mpv, IINA, VLC, yt-dlp, ffmpeg, curl).

### Fixed

- `-c` resume against stale history entries (written by the old provider with
  different anime ids) now warns and suggests `-C` instead of dying.
- The anime episode-list request (a ~1 MB JSON) got a longer timeout so it
  doesn't truncate on slow connections.
- IINA: the referer header is passed as `--mpv-http-header-fields=…` —
  `iina-cli` silently drops raw mpv options placed before the URL, so the
  header would never have reached mpv.
- Anime: the "any server" fallback was removed — it only ever selected
  MegaPlay embeds, which the decoder can't resolve — and variant URLs that
  are already absolute are no longer double-prefixed with the master's path.
- Anime: `-i`/`--info` is honored in the anime flow (prints title + episode
  count instead of launching the player).
- `do_download`: the yt-dlp fallback chain was rewritten — it no longer
  retries without the referer after a referer-gated failure.
- `--exit-after-play` now does what it promises: plays in the foreground,
  skips the control menu, and exits with the player's exit code. Exit codes
  in general are no longer flattened to 0 by the EXIT trap (previously
  `die`, Ctrl-C, and player exit codes all surfaced as 0).
- Interactive search prompts exit cleanly on EOF instead of busy-looping at
  100% CPU (`vicine < /dev/null` no longer hangs).
- Series player title: `get_episode_name` now shows only the played episode
  instead of dumping the whole season into the title bar.
- `vicine -U` replaces the script atomically (temp file + mv) and reports a
  clear failure when the target isn't writable, instead of silently
  succeeding.
- `--uninstall` reports an error if the file can't be removed.
- `-D` wins over `-i` regardless of flag order (except `-D -A`, which stays
  on the anime download-all path).
- Result and watch-history menus are now 1-based and unpadded (previously
  "00", "01"…); series episode numbers are normalized, so `-e 3` matches
  "Episode 03" if the API ever pads.
- `-q` is case-insensitive and `4k`/`4K` normalize to `2160p`.
- The mpv debug log moved to a per-run temp file that's cleaned up; no more
  shared/world-writable `/tmp/VICINE.mpv.log`.
- `-p iina` fails loudly when `iina-cli` isn't available instead of launching
  a silent "command not found".
- Anime quality labels fall back to the variant path when the master playlist
  omits `RESOLUTION`.
- Anime: `-D -A` download-all is no longer short-circuited by the info-only
  gate that `-D` sets internally (regression from the `-i` fix).
- `select_item` treats invalid/empty API JSON as "no results" instead of
  tripping an integer-comparison error.
- Watch history dedup uses a fixed-string match — slugs containing `[` or
  other regex characters no longer break the `grep` pattern.
- Help text lists `2160p` in the quality choices alongside `4K`.

### Added

- `awk`, `base64` and `od` joined the required tools for the anime provider
  (they decode the embed config); all ship with base systems / coreutils.

## [1.3.0] - 2026-09-18

### Added

- `vicine --uninstall` removes the script from disk; watch history is kept.
- `-v`/`--v` are accepted as version aliases alongside `-V`/`--version`.
- README documents installing via the AUR package (`yay -S vicine`).

### Changed

- Align the help text columns and fix the "series and anime" tagline typo.
- Switch npm publishing from GitHub Packages to npmjs.
- Automate GitHub Releases on `v*` tag push — notes are generated from the commits since the previous tag (skipped if the release already exists).
- Document the release flow and `anime` keyword in the README.

> **Version note:** releases previously numbered 1.3.3–1.4.0 were
> renumbered to 1.0.0–1.3.0. If your installed version shows one of the
> old numbers, reinstall to pick up the current scheme.

## [1.2.4] - 2026-09-18

### Fixed

- Restored the `-A`/`--anime` flag — it was swallowed as part of the query, so anime searches silently fell back to movie search and `-D` anime download-all was unreachable. Help now also documents `--dub`/`--sub`.
- `-D` no longer overrides `anime` mode — both `-A -D` and `-D -A` download every episode of an anime.
- History resume: multiple entries are now separate menu lines, so `-c` continues the entry you picked instead of always resuming the first one.
- The hicine → anime fallback is scoped to plain searches — `-i` (info) and `-D` (download-all) no longer turn an hicine outage into an anime search.
- Interactive selection restored: the result menu shows again in terminals (previously the first result was always auto-selected).
- `-q 4K` now matches `2160p` variants; the quality menus list `2160p` once instead of duplicating it as `4K`.
- A cancelled season-switch no longer errors on an empty pick.
- Titles containing `&#x27;`, `&#39;`, or `&#039;` are decoded correctly.

## [1.2.3] - 2026-09-17

- Automatic publishing on `v*` tag push.

## [1.2.2] - 2026-09-17

- Restore movie playback.
- `-D` downloads at the chosen quality instead of every quality variant.

## [1.2.1] - 2026-09-17

- Resolve stream URLs before download-all of movies, so downloads fetch the real stream (not the token page).

## [1.2.0] - 2026-09-17

- `-D`/`--download-all` downloads a whole series (all seasons) or an anime (all episodes).

## [1.1.2] - 2026-09-17

- Fix the update-check comparison.
- Fix download-all playback and selection/encoding/parsing bugs.

## [1.1.1] - 2026-09-17

- Fix the update version comparison.

## [1.1.0] - 2026-09-17

- Add the movie control menu and version bump.

## [1.0.0] - 2026-09-16

- Initial public release: search, browse trending/recent/collections, stream via mpv/iina/vlc, download via yt-dlp/ffmpeg/curl, series playback, anime via hianime.at, one-liner installer, and npm packaging.