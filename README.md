# vicine

free, open-source terminal tool to search, stream and download movies, series
and anime.

See the [CHANGELOG](CHANGELOG.md) for release history and
[disclaimer.md](disclaimer.md) for the legal notice.

## Features

- **Search** movies, series and anime by title
- **Browse** trending, recently added, and custom collections
- **Stream** directly in mpv, IINA, or VLC
- **Download** with yt-dlp, ffmpeg, or curl
- **Series support** - season/episode navigation with next/previous/replay
- **Anime support** - dub/sub audio via hianime.at
- **Automatic provider fallback** - when the hicine catalogue has no result,
  the search falls back to the hianime anime catalogue

Anime streams come from the ZokoAnime server. Some titles only offer
MegaPlay-based servers, which cannot be resolved - those show "No sources
found".

## Requirements

- A player: `mpv`, `vlc`, `iina`, or `termux-open-url`
- `curl` (the HTTP transport)
- A menu program: `fzf` (default), or `rofi` / `dmenu`
- For downloads: `yt-dlp`, `ffmpeg`, or `curl`
- To build: a stable Rust toolchain (edition 2021)

Linux, macOS, Termux and Windows are supported.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/install.sh | sh
```

Installs a prebuilt binary to `~/.local/bin` (set `INSTALL_DIR` or `VICINE_VERSION` to override).

Or with Cargo:

```sh
cargo install --git https://github.com/spaciousejar/vicine-cli.git
```

On Arch, install from the AUR: `yay -S vicine` (or `vicine-git` for the
latest commit). The package files are in [aur/](aur/).

Windows: download the `x86_64-pc-windows-msvc` zip from [Releases](https://github.com/spaciousejar/vicine-cli/releases) (or `cargo install --git https://github.com/spaciousejar/vicine-cli.git`).

### Termux (Android)

```sh
pkg update -y && pkg install -y curl fzf
INSTALL_DIR="$PREFIX/bin" curl -fsSL https://raw.githubusercontent.com/spaciousejar/vicine-cli/master/install.sh | sh
```

Playback uses `termux-open-url` by default. To use VLC, install VLC Android and run with `-p vlc-player` (a wrapper that opens `org.videolan.vlc`), or set `VICINE_PLAYER`.

## Usage

```sh
vicine batman                 # search and play
vicine -t movies              # trending
vicine -b bollywood_movies    # browse a collection
vicine -d euphoria            # download instead of playing
vicine -q 720p -e 3 "stranger things"
vicine -A --dub -e 3 "jujutsu kaisen"
vicine -c                     # continue from history
```

Run `vicine -h` for all options.

## Environment

| Variable | Meaning |
| --- | --- |
| `VICINE_PLAYER` | Player program or path (default: first of mpv/vlc, iina on macOS, termux-open-url on Termux) |
| `VICINE_MENU` | Menu program (default `fzf`) |
| `VICINE_MENU_FLAGS` | Extra flags for the menu program |
| `VICINE_QUALITY` | Default quality (`best`, `480p`, `720p`, `1080p`, `2160p`) |
| `VICINE_ANIME_MODE` | `dub` (default) or `sub` |
| `VICINE_SELECT_NTH` | Pick result N without a menu (same as `-n`) |
| `VICINE_DOWNLOAD_DIR` | Download directory (default `~/Movies`) |
| `VICINE_DL_JOBS` | Parallel downloads, capped at 16 (default 1) |
| `VICINE_HISTFILE` | Watch history file (default `~/.local/share/vicine/history`) |
| `VICINE_EXIT_AFTER_PLAY` | `1` plays in the foreground and exits with the player's code |
| `VICINE_NO_DETACH` | `1` keeps the player in the foreground |
| `VICINE_CURL` | HTTP client to run instead of `curl` |

Provider data (titles, URLs, metadata) comes from third-party providers.
Vicine validates stream URLs as HTTP(S) and probes sources before playback,
but it cannot guarantee provider correctness or availability.

## License

[GPL-3.0](LICENSE)
