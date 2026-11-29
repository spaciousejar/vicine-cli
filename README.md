# vicine

[![npm version](https://img.shields.io/npm/v/vicine?logo=npm)](https://www.npmjs.com/package/vicine)
[![npm downloads](https://img.shields.io/npm/dt/vicine)](https://www.npmjs.com/package/vicine)
[![AUR version](https://img.shields.io/aur/version/vicine)](https://aur.archlinux.org/packages/vicine)
[![License](https://img.shields.io/npm/l/vicine)](https://github.com/spaciousejar/vicine-cli/blob/master/LICENSE)

free, open-source terminal tool to search, stream and download movies, series and anime

See the [CHANGELOG](CHANGELOG.md) for release history.

## Table of Contents

- [Features](#features)
- [Installation](#installation)
- [Releasing](#releasing)
- [Dependencies](#dependencies)
- [Usage](#usage)
- [FAQ](#faq)
- [Contributing](#contributing)
- [License](#license)

## Features

- **Search** movies, series and anime by title
- **Browse** trending, recently added, and custom collections
- **Stream** directly in mpv, IINA, or VLC
- **Download** with yt-dlp, ffmpeg, or curl
- **Series support** — season/episode navigation with next/previous/replay controls
- **Anime support** — dub/sub audio via hianime.at
- **Automatic provider fallback** — when the hicine catalogue has no result
  or is down, the search falls back to the hianime anime catalogue

> Anime streams are pulled from the ZokoAnime server. Some titles only offer
> MegaPlay-based servers, which can't be resolved by the script — those show
> "No sources found".

## Trust & safety

- **Remote code:** the one-liner installer and `vicine -U` fetch remote scripts.
  `-U` only accepts HTTPS URLs under `raw.githubusercontent.com/spaciousejar/vicine-cli/`,
  refuses dot/encoded path segments, and syntax-checks before atomic replace; it
  is still a trust decision, not a cryptographic verification.
- **Provider data:** titles, URLs, and metadata come from third-party providers.
  Vicine validates stream URLs as HTTP(S) and probes sources before playback,
  but it cannot guarantee provider correctness or availability.
- **Search confidence:** nonsense or low-confidence queries return "no confident
  match" instead of selecting an unrelated popular title.

## Installation

### One-liner installer

```sh
curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/install.sh | sh
```

System-wide (requires root):

```sh
curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/install.sh | sudo sh -s /usr/local/bin
```

The installer installs `curl jq fzf mpv yt-dlp` (via apt/pacman/dnf/apk,
`pkg` on Termux, or Homebrew) and the script itself; `--no-deps` skips the
packages.

### Verified install

The one-liner runs remote code. For a verified install, download the script,
inspect it, then install:

```sh
curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/vicine -o vicine
sh -n vicine
install -Dm755 vicine ~/.local/bin/vicine
```

For releases, prefer a package manager (AUR/Homebrew/Scoop/Nix/npm) or verify
the tagged release artifact from GitHub Releases before installing.

### AUR (Arch)

```sh
yay -S vicine        # or: paru -S vicine
```

### Ubuntu / Debian

No packaged channel on these distros — use the one-liner installer above,
npm, or git.

### Homebrew (macOS)

```sh
brew tap spaciousejar/vicine-cli
brew trust spaciousejar/vicine-cli   # required by Homebrew 6.0+ tap-trust
brew install vicine
```

Installs `jq`, `fzf`, and the IINA app (vicine's default player on
macOS); brew skips IINA automatically when it's already installed. Use
`-p vlc` or `brew install mpv` if you don't want IINA.

### Nix

```sh
nix profile install github:spaciousejar/vicine-cli
```

### Scoop (Windows)

vicine runs natively in PowerShell 7.7.0 or newer. The Scoop manifest installs
`powershell` and `yt-dlp`, then creates a `vicine.cmd` shim that calls `pwsh`.
Git Bash and WSL are not needed.

```sh
scoop bucket add extras          # mpv and friends live here
scoop bucket add vicine-cli https://github.com/spaciousejar/vicine-cli
scoop install vicine-cli/vicine
```

Add a player with `scoop install extras/mpv`, IINA, or VLC. vicine does not
bundle a player.

The manifest downloads the raw `vicine.ps1` file from `master` and pins its
SHA-256 hash. When you cut a release, update the manifest `version`, `url`, and
`hash` together. Do not reuse the hash from an older tag.

### Termux (Android)

```sh
pkg install curl
curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/install.sh | sh
```

Termux reports itself as Linux, but it has neither `/tmp` nor `sudo`. The
installer therefore runs `pkg` (adding the `x11` repo for `mpv`), installs the
script into `$PREFIX/bin`, and uses `$TMPDIR` for its working files.

Playback goes through `termux-open-url` to an Android player, so install one
(VLC, for example) and let it handle `http`/`https` links. An Android intent
cannot carry headers, so vicine warns when a stream needs a `Referer` — those
titles may refuse to play. For terminal playback under
[Termux:X11](https://github.com/termux/termux-x11), run with
`VICINE_PLAYER=mpv`.

After `termux-setup-storage`, downloads default to `~/storage/downloads/Vicine`
(the folder the Android file manager and other apps can see); without it they
stay in `~/Movies`.

### Manual (git)

```sh
git clone https://github.com/spaciousejar/vicine-cli.git
cd vicine-cli
chmod +x vicine
```

Optionally, add it to your `$PATH`:

```sh
sudo cp vicine /usr/local/bin/vicine
```

### Also available

- **npm** (macOS, Linux): `npm install -g vicine`
- **WSL**: follow the Linux steps above (one-liner, AUR, or manual).

### Updating

- Installed via npm: `npm update -g vicine`
- Installed via AUR: `yay -S vicine` / `paru -S vicine` — **do not use
  `vicine -U`**: `/usr/bin/vicine` is root-owned and pacman-managed, so the
  self-update cannot (and should not) write it
- Installed via Homebrew: `brew trust spaciousejar/vicine-cli && brew upgrade vicine`
- Installed via Nix: `nix profile upgrade github:spaciousejar/vicine-cli`
- Installed via script/git: `vicine -U` (self-update from GitHub, upgrade-only)

### Uninstalling

- Installed via npm: `npm uninstall -g vicine`
- Installed via AUR: `sudo pacman -R vicine`
- Installed via Homebrew: `brew uninstall vicine && brew untap spaciousejar/vicine-cli`
- Installed via Nix: `nix profile remove vicine`
- Installed via script/git — the script removes itself:

  ```sh
  vicine --uninstall
  ```

- Watch history under `~/.local/share/vicine` is kept; delete it manually if you want it gone.

## Releasing

Releases are fully automated — one tag push is enough. The full policy
(when to tag, emergency releases, post-tag verification) lives in
[RELEASE.md](RELEASE.md); the short version:

```sh
# bump the version in `vicine` (version_number), `package.json`, and the
# CHANGELOG (move [Unreleased] to a dated release section); run the
# self-checks (`sh tests/*.sh`); commit, then:
git tag -a v1.5.0 -m "v1.5.0"
git push origin v1.5.0
```

`.github/workflows/publish.yml` then:

1. publishes `vicine@<version>` to npmjs
2. creates a GitHub Release with notes generated from the commits since the previous tag (skipped if the release already exists)

Publishing the release triggers [`.github/workflows/aur.yml`](.github/workflows/aur.yml), which bumps `pkgver`, recomputes the checksum, and pushes the AUR package (`aur/PKGBUILD`). It needs the `AUR_SSH_PRIVATE_KEY` repo secret (the SSH key registered at aur.archlinux.org).

[`.github/workflows/pkg-bump.yml`](.github/workflows/pkg-bump.yml) keeps the
repo-hosted packages current: on every release it rewrites the version and
checksum pins in the Homebrew formula (`Formula/vicine.rb`), the Scoop
manifest (`bucket/vicine.json`), and the Nix flake (`flake.nix`). It works
on `master` (not the tag ref) so its auto-commit can push.

[`.github/workflows/release-verify.yml`](.github/workflows/release-verify.yml)
then fails loudly if those pins didn't advance to the new tag, and
[`.github/workflows/tests.yml`](.github/workflows/tests.yml) runs the
self-checks (under `sh`, `dash` and `bash`) on every push and PR.

> Fedora/COPR, openSUSE/OBS and Debian/Ubuntu aren't packaged —
> they need accounts on copr.fedorainfracloud.org / build.opensuse.org,
> and Debian/Ubuntu has no PPA. Until then, vicine installs on those distros via npm, the one-liner, or
> git.

## Dependencies

| Required | Optional |
|----------|----------|
| `curl` | `ffmpeg` (fallback downloader when yt-dlp is absent) |
| `jq` | `vlc` |
| `sed`, `grep`, `awk` | `iina` (macOS) |
| `base64`, `od` (anime provider) | `aria2c` (16-connection download of direct links) |
| `fzf` (or `rofi`/`dmenu`) | |
| `mpv` (or `iina` on macOS) | |
| `yt-dlp` (downloads) | |

## Usage

```
vicine [options] [query]
```

### Examples

```sh
vicine batman                  # Search and play "batman"
vicine -s "death of robin hood" # Explicit search
vicine -t movies               # Browse trending movies
vicine -r                      # Recently added
vicine -d euphoria             # Download instead of play
vicine -b bollywood_movies --page 2 --limit 50   # Browse a collection page
vicine -q 720p -e 3 stranger things   # Play ep 3 in 720p
vicine -q 1080p -e 5-8 stranger things # Play eps 5-8 in 1080p
vicine -c                      # Continue from watch history
vicine -n 1 batman             # Play 2nd search result (non-interactive)
vicine "jujutsu kaisen"        # Search movies/series via hicine; falls back to hianime.at
vicine -A one piece            # Search anime directly on hianime.at
vicine anime "one piece"       # Bare `anime` keyword — same as -A
vicine -A --dub -e 3 "jujutsu kaisen"  # Anime ep 3, dubbed (dub is the default)
vicine -D -A "one piece"       # Download every episode of an anime
vicine -D -e 3-8 "stranger things"  # Download only eps 3-8 of a series
vicine -i batman               # Show info only (no play)
```

`-D` downloads land in `~/Movies/<Title>/season-N/` (override with
`VICINE_DOWNLOAD_DIR`), one at a time by default so each episode shows
yt-dlp's own progress bar; set `VICINE_DL_JOBS=2` (or more) for parallel
batches — per-job bars are suppressed then and a `[####------] done/total`
tally is shown instead. Movies keep the flat layout. An anime split into two
cours lists its episode numbers twice, so the second run goes to
`season-2/` rather than overwriting the first. A `-d`/`-D` run exits 1 if any
episode download fails. A play session exits 0 unless you set
`--exit-after-play`. That flag returns the player exit code. On Termux after
`termux-setup-storage`, the default is
`~/storage/downloads/Vicine` so the files land in shared storage.

The hicine API has no anime field. Only `-b anime` marks items as anime, so
only that path retries missing episodes through hianime during `-D`. For a
title found with a normal search, use `-A` or `-b anime` to get that retry.

### Options

| Flag | Description |
|------|-------------|
| `anime` | Bare keyword alias for `-A` (search anime via hianime.at) |
| `-s`, `--search` | Search movies/series/anime |
| `-A`, `--anime` | Search anime via hianime.at |
| `--dub` / `--sub` | Dub/sub audio for anime (default dub; `VICINE_ANIME_MODE=sub` to switch) |
| `-t`, `--trending` | Show trending content |
| `-r`, `--recent` | Show recently added |
| `-b`, `--browse` | Browse a collection |
| `-q`, `--quality` | Select quality (`best`, `480p`, `720p`, `1080p`, `2160p`; `4K` accepted as an alias) |
| `-e`, `--episode` | Play episode `N`, range `N-M`, or `-1` (latest); ranges also drive `-d` and `-D` downloads |
| `-c`, `--continue` | Continue from watch history |
| `-C`, `--clear-history` | Clear watch history |
| `-n`, `--select-nth` | Select result by index N (non-interactive) |
| `-U`, `--update` | Self-update from GitHub (upgrade-only, refuses downgrades) |
| `--uninstall` | Remove the script from disk (history is kept) |
| `--exit-after-play` | Play then exit, return player exit code |
| `-i`, `--info` | Show info only (no play) |
| `-d`, `--download` | Download instead of playing |
| `-D`, `--download-all` | Download a movie, whole series, or anime — interactive quality/season pickers; serial by default (yt-dlp bars), parallel opt-in via `VICINE_DL_JOBS` |
| `-p`, `--player` | Specify player (mpv, iina, vlc, termux-open-url) |
| `-V`, `-v`, `--version`, `--v` | Show version |
| `-h`, `--help` | Show help |
| `--rofi` | Use rofi instead of fzf |
| `--dmenu` | Use dmenu instead of fzf |
| `--no-detach` | Don't detach player |
| `--download-dir` | Set download directory |
| `--page N` | Browse page number (default 1) |
| `--limit N` | Items per browse page (default 1000) |

## FAQ

- **How do I choose the quality?** `-q`/`--quality` (`best`, `480p`, `720p`,
  `1080p`, `2160p`; `4K` is accepted as an alias).
- **Where do downloads go?** `~/Movies/<Title>/season-N/` by default; set
  `VICINE_DOWNLOAD_DIR` to change it. Movies keep the flat layout.
- **Can I watch dubbed anime?** Yes — dub is the default; use `--sub` (or
  `VICINE_ANIME_MODE=sub`) for subtitled Japanese.
- **Can I use VLC or IINA instead of mpv?** Yes — `-p vlc` / `-p iina`, or
  set `VICINE_PLAYER`.
- **Does it run on Android?** Yes, in [Termux](#termux-android) — the
  installer uses `pkg`, and playback is handed to an Android player via
  `termux-open-url`.
- **How do I download a whole series or anime?** `-D` downloads every
  episode (movies, series and anime); anime prompts for an episode range
  (e.g. `1-50`), series for the seasons. Non-TTY runs download everything at
  the chosen quality.
- **A title shows "No sources found"** — that server is MegaPlay-based and
  can't be resolved by the script; see the note under
  [Features](#features).
- **How do I update?** `npm update -g vicine`, `yay -S vicine` / `paru -S
  vicine` (AUR), `brew upgrade vicine`, or `vicine -U` for script installs.
  If something breaks, update first — stale versions hit retired provider
  endpoints.

## Contributing

See [CONTRIBUTING](CONTRIBUTING.md) for guidelines, [hacking](hacking.md)
for how the scraping works, and the [legal disclaimer](disclaimer.md).

## License

[GPL-3.0](LICENSE)