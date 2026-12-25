// Playback: hand a resolved URL to mpv/vlc/iina/termux-open-url, or to the
// download chain. Detached players keep their handle so the next episode can
// wait for the previous one to close.

use crate::config::Ctx;
use crate::http::is_http_url;
use crate::proc;
use crate::ui;
use std::process::{Child, Command, Stdio};

pub struct PlayOutcome {
    pub rc: i32,
    pub child: Option<Child>,
}

impl PlayOutcome {
    fn rc(rc: i32) -> Self {
        PlayOutcome { rc, child: None }
    }
}

pub fn check_stream_url(url: &str) {
    if !is_http_url(url) {
        ui::die(&format!(
            "Refusing non-HTTP stream URL from provider: {url}"
        ));
    }
}

fn status_rc(st: std::io::Result<std::process::ExitStatus>) -> i32 {
    match st {
        Ok(s) => proc::status_code(s),
        Err(_) => 127,
    }
}

/// Spawn a detached player. A spawn error is a failure (127), never a
/// silent success.
fn spawn(prog: &str, args: &[String]) -> (Option<Child>, i32) {
    match proc::spawn_detached(prog, args, Stdio::null(), Stdio::null()) {
        Ok(c) => (Some(c), 0),
        Err(e) => {
            ui::warn(&format!("Could not start {prog}: {e}"));
            (None, 127)
        }
    }
}

pub fn play_url(ctx: &Ctx, url: &str, name: &str, referer: Option<&str>) -> PlayOutcome {
    check_stream_url(url);
    if ctx.player_function != "download" {
        if let Some(code) = ctx.http.probe_code_follow(url, referer, 10) {
            if matches!(code, 401 | 403 | 404 | 410) {
                ui::warn(&format!(
                    "Source rejected the link (HTTP {code}). Try another quality (-q) or retry later."
                ));
                return PlayOutcome::rc(1);
            }
        }
        let body = ctx.http.body_range(url, "0-63", 6, 64);
        let body: String = String::from_utf8_lossy(&body)
            .chars()
            .filter(|c| !matches!(c, '\0' | '\n' | '\t' | '\r' | ' '))
            .collect::<String>()
            .to_lowercase();
        if body.starts_with("<!doc")
            || body.starts_with("<html")
            || body.starts_with("<?xml")
            || body.starts_with("accessdenied")
            || body.starts_with("notfound")
            || body.starts_with("forbidden")
        {
            ui::warn("Source returned a page/error instead of media. Try another quality (-q) or retry later.");
            return PlayOutcome::rc(1);
        }
    }
    let mut child = None;
    let rc;
    let hdr: Vec<String> = referer
        .map(|r| vec![format!("--http-header-fields=Referer:{r}")])
        .unwrap_or_default();
    let iina_hdr: Vec<String> = referer
        .map(|r| vec![format!("--mpv-http-header-fields=Referer:{r}")])
        .unwrap_or_default();
    let player = ctx.player_function.as_str();
    if player.contains("iina") {
        let mut args: Vec<String> = vec!["--no-stdin".into()];
        if ctx.exit_after() {
            args.push("--keep-running".into());
            args.extend(iina_hdr);
            args.push(format!("--mpv-force-media-title={name}"));
            args.push(url.to_string());
            rc = status_rc(Command::new(player).args(&args).status());
            return PlayOutcome::rc(rc);
        }
        let running =
            proc::run_ok("pgrep", &["-x", "IINA"]) || proc::run_ok("pgrep", &["-x", "iina-cli"]);
        if !running {
            args.push("--keep-running".into());
        }
        args.extend(iina_hdr);
        args.push(format!("--mpv-force-media-title={name}"));
        args.push(url.to_string());
        let (c, r) = spawn(player, &args);
        child = c;
        rc = r;
    } else if player.contains("mpv") {
        let remote = [
            "--force-seekable=yes",
            "--no-ytdl",
            "--cache=yes",
            "--demuxer-max-bytes=256MiB",
            "--demuxer-readahead-secs=120",
            "--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5",
        ];
        let mut args = hdr.clone();
        args.extend(remote.iter().map(|s| s.to_string()));
        args.push(format!("--force-media-title={name}"));
        args.push(url.to_string());
        if ctx.detach() && !ctx.exit_after() {
            let (c, r) = spawn(player, &args);
            child = c;
            rc = r;
        } else {
            rc = status_rc(Command::new(player).args(&args).status());
            return PlayOutcome::rc(rc);
        }
    } else if player.contains("termux-open") {
        if referer.is_some() {
            ui::warn(
                "termux-open-url cannot pass the Referer header; this stream may refuse to play.",
            );
        }
        let (c, r) = spawn(player, &[url.to_string()]);
        child = c;
        rc = r;
    } else if player == "download" {
        rc = crate::download::do_download(ctx, url, name, referer, false);
    } else {
        let mut args: Vec<String> = Vec::new();
        if let Some(r) = referer {
            args.push(format!("--http-referrer={r}"));
        }
        args.push(url.to_string());
        if ctx.exit_after() {
            rc = status_rc(Command::new(player).args(&args).status());
            return PlayOutcome::rc(rc);
        }
        let (c, r) = spawn(player, &args);
        child = c;
        rc = r;
    }
    PlayOutcome { rc, child }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mpv_gets_the_referer_and_title() {
        let dir = crate::test_support::temp_dir("player");
        let log = dir.join("args");
        let stub = crate::test_support::stub(
            &dir,
            "mpv-stub",
            &format!("#!/bin/sh\nprintf '%s\\n' \"$@\" > '{}'\n", log.display()),
        );
        let curl = crate::test_support::stub(&dir, "curl", "#!/bin/sh\nprintf '200'\n");
        let mut ctx = crate::test_support::ctx(&curl.display().to_string());
        ctx.player_function = stub.display().to_string();
        let out = play_url(
            &ctx,
            "https://cdn.test/a.m3u8",
            "My Title",
            Some("https://ref.test/"),
        );
        assert_eq!(out.rc, 0);
        let args = std::fs::read_to_string(&log).unwrap();
        assert!(
            args.contains("--http-header-fields=Referer:https://ref.test/"),
            "{args}"
        );
        assert!(args.contains("--force-media-title=My Title"), "{args}");
        assert!(args.contains("https://cdn.test/a.m3u8"), "{args}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
