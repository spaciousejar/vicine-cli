// vicine - watch and download movies, series and anime from the terminal.
// Entry point: parse arguments, then dispatch to the flows.

mod anime;
mod config;
mod download;
mod flow;
mod hicine;
mod history;
mod http;
mod player;
mod proc;
mod text;
mod ui;
mod update;

#[cfg(test)]
mod test_support;

use config::{Ctx, Mode};
use http::read_line_opt;

fn main() {
    // umask 077: history and staged downloads stay private.
    #[cfg(unix)]
    unsafe {
        libc::umask(0o077);
    }
    let (mut ctx, mode) = config::parse_args();
    let code = run(&mut ctx, mode);
    // -d/-D report the download result; interactive play always exits 0.
    if ctx.player_function == "download" || ctx.download_all_mode {
        std::process::exit(code);
    }
    std::process::exit(0);
}

fn ensure_query(ctx: &mut Ctx, missing: &str) -> String {
    while ctx.query.is_empty() {
        print!(
            "\x1b[2K\r{}{}  Search ▸ {}",
            ui::col(ui::C_CYAN),
            ui::col(ui::C_BOLD),
            ui::col(ui::C_RESET)
        );
        let _ = std::io::Write::flush(&mut std::io::stdout());
        match read_line_opt() {
            Some(line) => ctx.query = line,
            None => ui::die(missing),
        }
    }
    ctx.query.clone()
}

fn run(ctx: &mut Ctx, mode: Mode) -> i32 {
    match mode {
        Mode::Search => {
            let q = ensure_query(ctx, "No search query provided.");
            flow::cmd_search(ctx, &q).rc
        }
        Mode::Anime => {
            let q = ensure_query(ctx, "No anime search query provided.");
            anime::cmd_anime(ctx, &q)
        }
        Mode::Trending => {
            let q = ctx.query.clone();
            flow::cmd_trending(ctx, &q)
        }
        Mode::Recent => {
            let q = ctx.query.clone();
            flow::cmd_recent(ctx, &q)
        }
        Mode::Browse => {
            let c = ctx.browse_collection.clone();
            flow::cmd_browse(ctx, &c)
        }
        Mode::Continue => flow::cmd_history(ctx),
        Mode::ClearHistory => flow::cmd_clear_history(ctx),
        Mode::Info => {
            if ctx.query.is_empty() {
                ui::die("Missing query for info");
            }
            let q = ctx.query.clone();
            let out = flow::cmd_search(ctx, &q);
            if out.rc != 0 {
                std::process::exit(out.rc);
            }
            0
        }
        Mode::DownloadAll => {
            if ctx.query.is_empty() {
                ui::die("Missing query");
            }
            let q = ctx.query.clone();
            let out = flow::cmd_search(ctx, &q);
            if ctx.backup_used {
                std::process::exit(ctx.pc_rc);
            }
            match out.selected {
                Some(mut item) => flow::download_all_item(ctx, &mut item),
                None => 0,
            }
        }
    }
}
