// Runtime configuration: environment defaults, argument parsing and the
// dependency gate.

use crate::http::Http;
use crate::ui::{self, split_flags, MenuCfg};
use std::io::IsTerminal;
use std::path::PathBuf;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
pub const HICINE_BASE: &str = "https://hicine.one";
pub const ANIME_BASE: &str = "https://hianime.at";
pub const ANIME_EMBED_REF: &str = "https://zokoanime.video/";
pub const VICINE_UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36";

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Search,
    Anime,
    Trending,
    Recent,
    Browse,
    Info,
    Continue,
    ClearHistory,
    DownloadAll,
}

pub struct Ctx {
    pub quality: String,
    pub requested_eps: String,
    pub select_nth: Option<String>,
    pub exit_after_play: String,
    pub no_detach: String,
    pub info_only: bool,
    pub download_all_mode: bool,
    pub download_dir: PathBuf,
    pub dl_jobs: usize,
    pub menu: MenuCfg,
    pub player_function: String,
    pub anime_mode: String,
    pub histfile: PathBuf,
    pub browse_page: u64,
    pub browse_limit: usize,
    pub browse_type: String,
    pub browse_collection: String,
    pub query: String,
    pub resume_season: Option<String>,
    pub resume_ep: Option<String>,
    pub backup_used: bool,
    pub pc_rc: i32,
    pub in_chain: bool,
    pub http: Http,
}

impl Ctx {
    pub fn exit_after(&self) -> bool {
        self.exit_after_play == "1"
    }

    /// The mpv branch detaches only when no_detach is exactly "0".
    pub fn detach(&self) -> bool {
        self.no_detach == "0"
    }
}

pub fn is_termux() -> bool {
    std::env::var("PREFIX")
        .map(|p| p.contains("/com.termux/"))
        .unwrap_or(false)
        || std::env::var_os("TERMUX_VERSION").is_some()
}

fn home() -> PathBuf {
    std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(PathBuf::from)
        .unwrap_or_default()
}

fn default_player() -> Option<String> {
    if is_termux() {
        crate::proc::failover("termux-open-url,mpv,vlc")
    } else {
        crate::proc::failover("mpv,vlc")
    }
}

fn detect_player() -> String {
    if let Ok(p) = std::env::var("VICINE_PLAYER") {
        return p;
    }
    if cfg!(target_os = "macos") {
        crate::proc::failover("iina,/Applications/IINA.app/Contents/MacOS/iina-cli,mpv")
            .unwrap_or_default()
    } else {
        default_player().unwrap_or_default()
    }
}

fn numeric_env(name: &str, default: u64) -> u64 {
    match std::env::var(name) {
        Ok(v) if !v.is_empty() => v.parse().unwrap_or_else(|_| {
            ui::die(&format!("{name} must be a number"));
        }),
        _ => default,
    }
}

pub fn parse_args() -> (Ctx, Mode) {
    let mut quality = std::env::var("VICINE_QUALITY").unwrap_or_else(|_| "best".into());
    let mut requested_eps = String::new();
    let mut select_nth = std::env::var("VICINE_SELECT_NTH")
        .ok()
        .filter(|s| !s.is_empty());
    let mut exit_after_play =
        std::env::var("VICINE_EXIT_AFTER_PLAY").unwrap_or_else(|_| "0".into());
    let mut no_detach = std::env::var("VICINE_NO_DETACH").unwrap_or_else(|_| "0".into());
    let mut info_only = false;
    let mut download_all_mode = false;
    let mut player_function = detect_player();
    let mut anime_mode = std::env::var("VICINE_ANIME_MODE").unwrap_or_else(|_| "dub".into());
    let mut browse_page: u64 = 1;
    let mut browse_limit: usize = 1000;
    let mut query = String::new();
    let mut mode: Option<Mode> = None;
    let mut browse_col = String::new();

    let menu_program = std::env::var("VICINE_MENU").unwrap_or_else(|_| "fzf".into());
    let menu_extra = split_flags(&std::env::var("VICINE_MENU_FLAGS").unwrap_or_default());
    let mut menu_cfg = MenuCfg {
        program: menu_program,
        extra: menu_extra,
        multi: Vec::new(),
    };

    let mut download_dir = match std::env::var_os("VICINE_DOWNLOAD_DIR") {
        Some(d) => PathBuf::from(d),
        None => {
            let h = home();
            if is_termux() && h.join("storage/downloads").is_dir() {
                h.join("storage/downloads/Vicine")
            } else {
                h.join("Movies")
            }
        }
    };

    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0usize;
    while i < args.len() {
        let arg = args[i].as_str();
        let take = |i: &mut usize, what: &str| -> String {
            *i += 1;
            match args.get(*i) {
                Some(v) if !v.is_empty() => v.clone(),
                _ => ui::die(&format!("Missing value for {what}")),
            }
        };
        match arg {
            "-s" | "--search" => mode = Some(Mode::Search),
            "-A" | "--anime" => mode = Some(Mode::Anime),
            "--dub" => anime_mode = "dub".into(),
            "--sub" => anime_mode = "sub".into(),
            "-t" | "--trending" => mode = Some(Mode::Trending),
            "-r" | "--recent" => mode = Some(Mode::Recent),
            "-b" | "--browse" => {
                mode = Some(Mode::Browse);
                i += 1;
                match args.get(i) {
                    Some(v) if !v.is_empty() => browse_col = v.clone(),
                    _ => ui::die("Missing collection name for -b"),
                }
            }
            "-i" | "--info" => {
                mode.get_or_insert(Mode::Info);
                info_only = true;
            }
            "-d" | "--download" => player_function = "download".into(),
            "-D" | "--download-all" => {
                info_only = true;
                download_all_mode = true;
                mode.get_or_insert(Mode::DownloadAll);
            }
            "-p" | "--player" => player_function = take(&mut i, "-p/--player"),
            "-q" | "--quality" => quality = take(&mut i, "-q/--quality"),
            "-e" | "--episode" => requested_eps = take(&mut i, "-e/--episode"),
            "-n" | "--select-nth" => select_nth = Some(take(&mut i, "-n/--select-nth")),
            "-c" | "--continue" => mode = Some(Mode::Continue),
            "-C" | "--clear-history" => mode = Some(Mode::ClearHistory),
            "--exit-after-play" => {
                exit_after_play = "1".into();
                no_detach = "1".into();
            }
            "-U" | "--update" => crate::update::update_script(),
            "--uninstall" => crate::update::uninstall_self(),
            "-V" | "-v" | "--version" | "--v" | "version" => version_info(),
            "-h" | "--help" | "help" => help_info(),
            "--rofi" => menu_cfg.program = "rofi".into(),
            "--dmenu" => menu_cfg.program = "dmenu".into(),
            "--no-detach" => no_detach = "1".into(),
            "--download-dir" => download_dir = PathBuf::from(take(&mut i, "--download-dir")),
            "--page" => {
                let v = take(&mut i, "--page");
                browse_page = v
                    .parse()
                    .unwrap_or_else(|_| ui::die("--page must be a number"));
            }
            "--limit" => {
                let v = take(&mut i, "--limit");
                browse_limit = v
                    .parse()
                    .unwrap_or_else(|_| ui::die("--limit must be a number"));
            }
            "trending" => mode = Some(Mode::Trending),
            "recent" => mode = Some(Mode::Recent),
            "browse" => mode = Some(Mode::Browse),
            "search" => mode = Some(Mode::Search),
            "info" => mode = Some(Mode::Info),
            "anime" => mode = Some(Mode::Anime),
            _ => {
                query = if query.is_empty() {
                    arg.to_string()
                } else {
                    format!("{query} {arg}")
                };
            }
        }
        i += 1;
    }

    // Non-terminal fallback, only when the user didn't force a menu program.
    if !std::io::stdin().is_terminal() && std::env::var_os("VICINE_MENU").is_none() {
        if crate::proc::have("dmenu") {
            menu_cfg.program = "dmenu".into();
        } else if crate::proc::have("rofi") {
            menu_cfg.program = "rofi".into();
        } else if select_nth.is_none() {
            ui::die("No interactive menu in a non-terminal. Pass -n N to select a result.");
        }
    }

    let mut dl_jobs = numeric_env("VICINE_DL_JOBS", 1);
    if dl_jobs > 16 {
        ui::warn(&format!("VICINE_DL_JOBS capped at 16 (was {dl_jobs})."));
        dl_jobs = 16;
    }

    if let Some(n) = &select_nth {
        if n.parse::<usize>().is_err() {
            ui::die("--select-nth must be a non-negative integer");
        }
    }

    menu_cfg.multi = match menu_cfg.program.as_str() {
        "fzf" => vec!["-m".into()],
        "rofi" => vec!["-multi-select".into()],
        _ => Vec::new(),
    };

    if player_function.contains(char::is_whitespace) {
        ui::die(&format!(
            "Player must be a single program name or path: {player_function}"
        ));
    }

    // Dependency gate. sed/grep/jq are internalized by the port; curl remains
    // the HTTP transport.
    let mode_now = mode.unwrap_or(Mode::Search);
    let http = Http::new();
    if mode_now != Mode::ClearHistory && !crate::proc::have(&http.curl) {
        ui::die(&format!("curl not found: {}", http.curl));
    }
    if mode_now != Mode::ClearHistory {
        // A menu is only needed where one can actually open: an info run with
        // -n never opens one, and a piped -D runs its prompts headless.
        let headless_pick = select_nth.is_some() && !std::io::stdin().is_terminal();
        let no_menu = (info_only && !download_all_mode && select_nth.is_some())
            || (download_all_mode && headless_pick);
        if !no_menu && !crate::proc::have(&menu_cfg.program) {
            ui::die(&format!(
                "Program {} not found. Please install it.",
                menu_cfg.program
            ));
        }
        if !info_only && !download_all_mode {
            check_player(&player_function);
        }
    }

    let mode = mode.unwrap_or(Mode::Search);
    let mut mode = mode;
    if download_all_mode && matches!(mode, Mode::Search | Mode::Info) {
        mode = Mode::DownloadAll;
    }

    quality = quality.to_lowercase();
    if quality == "4k" {
        quality = "2160p".into();
    }

    let histfile = std::env::var_os("VICINE_HISTFILE")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".local/share/vicine/history"));
    if let Some(dir) = histfile.parent() {
        let _ = std::fs::create_dir_all(dir);
    }

    let browse_type = match browse_col.as_str() {
        "hollywood_movies" | "movies" => "type=movie&industry=hollywood".into(),
        "hollywood_series" | "series" => "type=series&industry=hollywood".into(),
        "bollywood_series" => "type=series&industry=bollywood".into(),
        "bollywood_movies" => "type=movie&industry=bollywood".into(),
        "anime" => "type=anime".into(),
        _ => String::new(),
    };
    if mode == Mode::Browse {
        if browse_col.is_empty() {
            ui::die("Missing collection name");
        }
        if browse_type.is_empty() {
            ui::die(&format!(
                "Unknown collection: {browse_col} (try movies, series, bollywood_movies, bollywood_series, anime)"
            ));
        }
    }

    let ctx = Ctx {
        quality,
        requested_eps,
        select_nth,
        exit_after_play,
        no_detach,
        info_only,
        download_all_mode,
        download_dir,
        dl_jobs: dl_jobs as usize,
        menu: menu_cfg,
        player_function,
        anime_mode,
        histfile,
        browse_page,
        browse_limit,
        browse_type,
        browse_collection: browse_col,
        query,
        resume_season: None,
        resume_ep: None,
        backup_used: false,
        pc_rc: 0,
        in_chain: false,
        http,
    };
    (ctx, mode)
}

fn check_player(player: &str) {
    if player.is_empty() {
        ui::die("No player found. Install mpv or vlc, or set VICINE_PLAYER.");
    }
    if player == "download" {
        if crate::proc::failover("yt-dlp,ffmpeg").is_none() {
            ui::die("Need yt-dlp or ffmpeg for downloads");
        }
        return;
    }
    // which() checks an exact path directly and a bare name on PATH, so a
    // full path to mpv works even when mpv is not on PATH.
    if crate::proc::have(player) {
        return;
    }
    if player.contains("iina") {
        ui::die(
            "iina-cli not found in PATH. Install IINA or set VICINE_PLAYER to the iina-cli path.",
        );
    }
    ui::die(&format!("Program {player} not found. Please install it."));
}

fn prog_name() -> String {
    std::env::args()
        .next()
        .map(|a| {
            std::path::Path::new(&a)
                .file_name()
                .map(|f| f.to_string_lossy().into_owned())
                .unwrap_or(a)
        })
        .unwrap_or_else(|| "vicine".into())
}

pub fn version_info() -> ! {
    println!("{VERSION}");
    std::process::exit(0);
}

pub fn help_info() -> ! {
    let p = prog_name();
    let (cyan, bold, dim, gray, white, reset) = (
        ui::col(ui::C_CYAN),
        ui::col(ui::C_BOLD),
        ui::col(ui::C_DIM),
        ui::col(ui::C_GRAY),
        ui::col(ui::C_WHITE),
        ui::col(ui::C_RESET),
    );
    println!();
    println!("  {cyan}{bold}  vicine{reset} {dim}v{VERSION}{reset}  {gray}Watch and download movies, series and anime for free{reset}");
    println!();
    println!("{white}Usage:{reset}");
    println!("    {p} [options] [query]");
    println!("    {p} [query] [options]");
    println!();
    println!("{white}Commands:{reset}");
    println!("    {dim}(default){reset}               Search and play");
    println!();
    println!("{white}Options:{reset}");
    let rows: &[(&str, &str)] = &[
        ("-s, --search", "Search movies/series/anime"),
        ("-A, --anime", "Search anime directly (hianime.at)"),
        (
            "--dub / --sub",
            "Dub/sub audio for anime (default dub; VICINE_ANIME_MODE=sub to switch)",
        ),
        ("-t, --trending", "Show trending content"),
        ("-r, --recent", "Show recently added"),
        ("-b, --browse", "Browse a collection"),
        (
            "-q, --quality",
            "Select quality (best/480p/720p/1080p/2160p/4K)",
        ),
        ("-e, --episode", "Play episode N, N-M, or -1 (latest)"),
        (
            "-n, --select-nth",
            "Select result by index N (non-interactive)",
        ),
        ("-c, --continue", "Continue from history"),
        ("-C, --clear-history", "Clear watch history"),
        ("-U, --update", "Update vicine"),
        ("--uninstall", "Remove vicine from disk"),
        ("-i, --info", "Show info only (no play)"),
        ("-d, --download", "Download instead of playing"),
        ("-D, --download-all", "Download full series or anime"),
        (
            "-p, --player",
            "Specify player (mpv, iina, vlc, termux-open-url)",
        ),
        ("-V, --version, -v, --v", "Show version"),
        ("-h, --help", "Show this help"),
        ("--rofi", "Use rofi instead of fzf"),
        ("--dmenu", "Use dmenu instead of fzf"),
        ("--no-detach", "Don't detach player"),
        (
            "--exit-after-play",
            "Play then exit, return player exit code",
        ),
        ("--download-dir", "Set download directory"),
        ("--page N", "Browse page N (default 1)"),
        ("--limit N", "Items per browse page (default 1000)"),
    ];
    for (flag, desc) in rows {
        println!("    {cyan}{flag}{reset}  {desc}");
    }
    println!();
    println!("{white}Examples:{reset}");
    for ex in [
        format!("{p} batman"),
        format!("{p} -t movies"),
        format!("{p} -d euphoria"),
        format!("{p} -b bollywood_movies"),
        format!("{p} -q 720p -e 3 stranger things"),
        format!("{p} -A --dub -e 3 \"jujutsu kaisen\""),
        format!("{p} -c"),
    ] {
        println!("    {gray}{ex}{reset}");
    }
    println!();
    std::process::exit(0);
}
