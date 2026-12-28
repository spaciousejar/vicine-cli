// Download chain: yt-dlp -> ffmpeg -> curl, staged through .part and
// renamed on success, with dead-link probes and error-page rejection.

use crate::config::Ctx;
use crate::http::is_http_url;
use crate::player;
use crate::proc;
use crate::text::sanitize;
use crate::ui;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

/// First real file for a download base path, ignoring staging suffixes.
pub fn dl_find(base: &Path) -> Option<PathBuf> {
    let dir = match base.parent() {
        Some(d) if !d.as_os_str().is_empty() => d.to_path_buf(),
        _ => PathBuf::from("."),
    };
    let name = base.file_name()?.to_string_lossy().into_owned();
    let prefix = format!("{name}.");
    let mut found: Vec<PathBuf> = std::fs::read_dir(dir)
        .ok()?
        .flatten()
        .filter_map(|e| {
            let f = e.file_name().to_string_lossy().into_owned();
            let suffix = f.strip_prefix(&prefix)?;
            if suffix == "part" || suffix == "ytdl" {
                return None;
            }
            Some(e.path())
        })
        .collect();
    found.sort();
    found.into_iter().next()
}

fn remove_matching(base: &Path) {
    let (Some(dir), Some(name)) = (base.parent(), base.file_name()) else {
        return;
    };
    let dir = if dir.as_os_str().is_empty() {
        Path::new(".")
    } else {
        dir
    };
    let prefix = format!("{}.", name.to_string_lossy());
    if let Ok(rd) = std::fs::read_dir(dir) {
        for e in rd.flatten() {
            if e.file_name().to_string_lossy().starts_with(&prefix) {
                let _ = std::fs::remove_file(e.path());
            }
        }
    }
}

/// Reject HTML/XML/JSON/plain-text error bodies masquerading as media.
pub fn stage_ok(path: &Path) -> bool {
    let mut head = [0u8; 16];
    let n = std::fs::File::open(path)
        .and_then(|mut f| f.read(&mut head))
        .unwrap_or(0);
    if n == 0 {
        let _ = std::fs::remove_file(path);
        return false;
    }
    let text: Vec<u8> = head[..n].iter().copied().filter(|b| *b != 0).collect();
    let text = String::from_utf8_lossy(&text).into_owned();
    let bad = [
        "<!",
        "<html",
        "<HTML",
        "<?xml",
        "{",
        "[",
        "#EXT",
        "\"Access denied\"",
        "\"Not Found\"",
        "\"Not found\"",
        "\"Forbidden\"",
    ];
    if bad.iter().any(|p| text.starts_with(p)) {
        let _ = std::fs::remove_file(path);
        return false;
    }
    true
}

fn run_inherit(prog: &str, args: &[String]) -> i32 {
    match Command::new(prog).args(args).status() {
        Ok(st) => proc::status_code(st),
        Err(_) => 127,
    }
}

/// Final file and extension-less base paths for a download name. Any `..` or
/// `.` path component in the name drops the whole subdirectory, so a hostile
/// title can never leave `download_dir`.
fn target_paths(download_dir: &Path, name: &str) -> (PathBuf, PathBuf) {
    let p = Path::new(name);
    let mut dl_dir = p
        .parent()
        .map(|d| d.to_string_lossy().into_owned())
        .unwrap_or_default();
    let dl_name = p
        .file_name()
        .map(|f| f.to_string_lossy().into_owned())
        .unwrap_or_default();
    let probe = format!("/{dl_dir}/");
    if probe.contains("/../") || probe.contains("/./") {
        dl_dir.clear();
    }
    let safe = sanitize(&dl_name);
    let mut file = download_dir.to_path_buf();
    if !dl_dir.is_empty() {
        for comp in dl_dir.split('/') {
            file.push(comp);
        }
    }
    file.push(format!("{safe}.mp4"));
    let base = {
        let name = file
            .file_name()
            .map(|f| f.to_string_lossy().into_owned())
            .unwrap_or_default();
        let stem = name.strip_suffix(".mp4").unwrap_or(&name).to_string();
        file.with_file_name(stem)
    };
    (file, base)
}

/// Cross-process lock for one output path, so two vicine runs cannot write
/// the same episode at once. Lock files live beside the history file; the
/// kernel releases the lock when the process dies.
fn lock_download(ctx: &Ctx, base: &Path) -> Option<std::fs::File> {
    let dir = ctx.histfile.parent()?.join("dl-locks");
    std::fs::create_dir_all(&dir).ok()?;
    // The same file reached through another spelling (relative path,
    // symlinked home) must hash the same.
    let key = base
        .parent()
        .and_then(|d| std::fs::canonicalize(d).ok())
        .map(|d| d.join(base.file_name().unwrap_or_default()))
        .unwrap_or_else(|| base.to_path_buf());
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in key.to_string_lossy().bytes() {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    let file = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(dir.join(format!("{h:016x}.lock")))
        .ok()?;
    match file.try_lock() {
        Ok(()) => {}
        Err(std::fs::TryLockError::WouldBlock) => {
            // A contended lock belongs to a live download, which can take an
            // hour: wait for it instead of giving up after a fixed time.
            crate::ui::info("Waiting for another vicine download of this episode...");
            if file.lock().is_err() {
                ui::warn(&format!("Could not lock download: {}", base.display()));
                return None;
            }
        }
        Err(_) => {
            ui::warn(&format!("Could not lock download: {}", base.display()));
            return None;
        }
    }
    prune_lock_dir(&dir);
    Some(file)
}

/// One lock file per episode path, so drop the ones idle for a month. Only
/// files nobody holds are removed; once per process is enough.
fn prune_lock_dir(dir: &Path) {
    static PRUNED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    if PRUNED.swap(true, std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let Some(cutoff) =
        std::time::SystemTime::now().checked_sub(std::time::Duration::from_secs(30 * 24 * 3600))
    else {
        return;
    };
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    for e in rd.flatten() {
        let idle = e
            .metadata()
            .and_then(|m| m.modified())
            .map(|t| t < cutoff)
            .unwrap_or(false);
        if !idle {
            continue;
        }
        let Ok(f) = std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(e.path())
        else {
            continue;
        };
        if f.try_lock().is_ok() {
            drop(f);
            let _ = std::fs::remove_file(e.path());
        }
    }
}

pub fn do_download(ctx: &Ctx, url: &str, name: &str, referer: Option<&str>, quiet: bool) -> i32 {
    if url.is_empty() {
        ui::die("No URL to download");
    }
    player::check_stream_url(url);

    let (file, base) = target_paths(&ctx.download_dir, name);
    if let Some(d) = file.parent() {
        let _ = std::fs::create_dir_all(d);
    }
    let _lock = match lock_download(ctx, &base) {
        Some(f) => f,
        None => {
            ui::warn(&format!("Could not lock download: {}", base.display()));
            return 1;
        }
    };

    if let Some(existing) = dl_find(&base) {
        ui::warn(&format!(
            "Already exists: {} (delete it if a previous download was interrupted)",
            existing.display()
        ));
        return 0;
    }

    if is_http_url(url) {
        if let Some(code) = ctx.http.probe_code_follow(url, referer, 10) {
            if matches!(code, 401 | 403 | 404 | 410) {
                ui::warn(&format!(
                    "Source rejected the link (HTTP {code}). Try another quality, -A for anime, or retry later."
                ));
                return 1;
            }
        }
    }

    ui::info(&format!(
        "Downloading: {}",
        file.file_name().unwrap_or_default().to_string_lossy()
    ));

    let part = file.with_file_name(format!(
        "{}.part",
        file.file_name()
            .map(|f| f.to_string_lossy())
            .unwrap_or_default()
    ));
    let mut yt: Vec<String> = vec!["--no-warnings".into(), "--quiet".into()];
    if quiet {
        yt.push("--no-progress".into());
    } else {
        yt.push("--progress".into());
    }
    if !url.contains(".m3u8") && !url.contains(".mpd") && proc::have("aria2c") {
        yt.push("--downloader".into());
        yt.push("aria2c".into());
    }

    if proc::have("yt-dlp") {
        let mut args = yt.clone();
        args.push("--no-playlist".into());
        if let Some(r) = referer {
            args.push("--referer".into());
            args.push(r.into());
        }
        for a in [
            "--no-skip-unavailable-fragments",
            "--fragment-retries",
            "5",
            "--socket-timeout",
            "30",
            "-N",
            "16",
        ] {
            args.push(a.into());
        }
        args.push("-o".into());
        args.push(file.display().to_string());
        args.push(url.into());
        let rc = run_inherit("yt-dlp", &args);
        if rc >= 130 {
            ui::warn("Interrupted.");
            let _ = std::fs::remove_file(&file);
            return rc;
        }
        if rc == 0 && stage_ok(&file) {
            ui::ok(&format!("Saved: {}", file.display()));
            return 0;
        }
        // yt-dlp sometimes finishes the transfer but fails its own rename.
        let part_size = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
        if rc != 0
            && part_size > 10_485_760
            && stage_ok(&part)
            && crate::proc::atomic_replace(&part, &file)
        {
            ui::ok(&format!(
                "Saved: {} (yt-dlp .part recovery)",
                file.display()
            ));
            return 0;
        }
        if rc != 0 {
            let _ = std::fs::remove_file(&file);
            let _ = std::fs::remove_file(&part);
            let mut args = yt.clone();
            args.push("--no-playlist".into());
            if let Some(r) = referer {
                args.push("--referer".into());
                args.push(r.into());
            }
            for a in [
                "--no-skip-unavailable-fragments",
                "--fragment-retries",
                "5",
                "--socket-timeout",
                "30",
                "-N",
                "16",
            ] {
                args.push(a.into());
            }
            args.push("-o".into());
            args.push(format!("{}.%(ext)s", base.display()));
            args.push(url.into());
            let rc = run_inherit("yt-dlp", &args);
            if rc >= 130 {
                ui::warn("Interrupted.");
                remove_matching(&base);
                return rc;
            }
            let real = dl_find(&base);
            if rc == 0 {
                if let Some(real) = real {
                    if stage_ok(&real) {
                        ui::ok(&format!("Saved: {}", real.display()));
                        return 0;
                    }
                }
            }
            remove_matching(&base);
        }
        let _ = std::fs::remove_file(&file);
    }

    let _ = std::fs::remove_file(&part);
    let _ = std::fs::remove_file(format!("{}.part", part.display()));

    if proc::have("ffmpeg") {
        let mut args: Vec<String> = vec![
            "-y".into(),
            "-extension_picky".into(),
            "0".into(),
            "-loglevel".into(),
            "error".into(),
            "-rw_timeout".into(),
            "60000000".into(),
        ];
        if let Some(r) = referer {
            args.push("-headers".into());
            args.push(format!("Referer: {r}\r\n"));
        }
        for a in ["-i", url, "-c", "copy"] {
            args.push(a.into());
        }
        args.push(part.display().to_string());
        let rc = match Command::new("ffmpeg")
            .args(&args)
            .stderr(Stdio::null())
            .status()
        {
            Ok(st) => proc::status_code(st),
            Err(_) => 127,
        };
        if rc >= 130 {
            ui::warn("Interrupted.");
            let _ = std::fs::remove_file(&part);
            return rc;
        }
        if rc == 0 && stage_ok(&part) && crate::proc::atomic_replace(&part, &file) {
            ui::ok(&format!("Saved: {}", file.display()));
            return 0;
        }
        let _ = std::fs::remove_file(&part);
    }

    let rc = ctx.http.download_to(url, referer, &part);
    if rc >= 130 {
        ui::warn("Interrupted.");
        let _ = std::fs::remove_file(&part);
        return rc;
    }
    if rc == 0 && stage_ok(&part) && crate::proc::atomic_replace(&part, &file) {
        ui::ok(&format!("Saved: {}", file.display()));
        return 0;
    }
    let _ = std::fs::remove_file(&part);
    ui::warn(&format!("Download failed: {url}"));
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn download_path_cannot_escape_the_download_dir() {
        let root = Path::new("/movies");
        for name in ["../evil/../../x", "..", "/etc/passwd", "a/./b/c"] {
            let (file, base) = target_paths(root, name);
            assert!(file.starts_with(root), "{name}: {}", file.display());
            assert!(base.starts_with(root), "{name}: {}", base.display());
        }
    }

    #[test]
    fn download_path_keeps_normal_folders() {
        let (file, base) = target_paths(Path::new("/movies"), "Title/season-1/S1E01");
        assert_eq!(file, Path::new("/movies/Title/season-1/S1E01.mp4"));
        assert_eq!(base, Path::new("/movies/Title/season-1/S1E01"));
    }
}

#[cfg(test)]
mod stage_tests {
    use super::*;

    #[test]
    fn stage_ok_rejects_pages_and_playlists() {
        let dir = crate::test_support::temp_dir("stage");
        let write = |name: &str, body: &[u8]| {
            let p = dir.join(name);
            std::fs::write(&p, body).unwrap();
            p
        };
        assert!(!stage_ok(&write("a", b"#EXTM3U\n#EXT-X-VERSION:3\n")));
        assert!(!stage_ok(&write("b", b"<!doctype html>")));
        assert!(!stage_ok(&write("c", b"{\"error\":true}")));
        assert!(stage_ok(&write(
            "d",
            &[0, 0, 0, 20, b'f', b't', b'y', b'p']
        )));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
