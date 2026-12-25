// Process helpers: `command -v`, exit-code normalization, detached spawns.

use crate::ui;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Stdio};

/// Exit code the way a POSIX shell reports it: 128+signal when killed.
pub fn status_code(st: ExitStatus) -> i32 {
    if let Some(c) = st.code() {
        return c;
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        if let Some(sig) = st.signal() {
            return 128 + sig;
        }
    }
    1
}

fn is_executable(p: &Path) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::metadata(p)
            .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
            .unwrap_or(false)
    }
    #[cfg(not(unix))]
    {
        p.is_file()
    }
}

/// `command -v`: a path with '/' (or '\' on Windows) is checked directly,
/// a bare name via PATH. On Windows, PATHEXT extensions are tried.
pub fn which(prog: &str) -> Option<PathBuf> {
    if prog.is_empty() {
        return None;
    }
    if prog.contains('/') || prog.contains('\\') {
        let p = PathBuf::from(prog);
        return is_executable(&p).then_some(p);
    }
    let path = std::env::var_os("PATH")?;
    #[cfg(windows)]
    {
        let exts: Vec<String> = std::env::var("PATHEXT")
            .unwrap_or_else(|_| ".EXE;.CMD;.BAT;.COM".into())
            .split(';')
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string())
            .collect();
        for dir in std::env::split_paths(&path) {
            let p = dir.join(prog);
            if is_executable(&p) {
                return Some(p);
            }
            for ext in &exts {
                let p = dir.join(format!("{prog}{ext}"));
                if is_executable(&p) {
                    return Some(p);
                }
            }
        }
        None
    }
    #[cfg(not(windows))]
    {
        std::env::split_paths(&path)
            .map(|d| d.join(prog))
            .find(|p| is_executable(p))
    }
}

pub fn have(prog: &str) -> bool {
    which(prog).is_some()
}

/// Rename `from` to `to`, replacing an existing target. Windows rename fails
/// when the target exists, so swap via a backup there.
pub fn atomic_replace(from: &Path, to: &Path) -> bool {
    #[cfg(not(windows))]
    {
        std::fs::rename(from, to).is_ok()
    }
    #[cfg(windows)]
    {
        if std::fs::rename(from, to).is_ok() {
            return true;
        }
        let mut backup = to.as_os_str().to_os_string();
        backup.push(".bak");
        let backup = PathBuf::from(backup);
        let _ = std::fs::remove_file(&backup);
        if std::fs::rename(to, &backup).is_ok() {
            if std::fs::rename(from, to).is_ok() {
                let _ = std::fs::remove_file(&backup);
                return true;
            }
            let _ = std::fs::rename(&backup, to);
            return false;
        }
        std::fs::rename(from, to).is_ok()
    }
}

/// First available program from a comma-separated list.
pub fn failover(list: &str) -> Option<String> {
    list.split(',')
        .map(str::trim)
        .find(|p| !p.is_empty() && have(p))
        .map(str::to_string)
}

pub fn run_ok(prog: &str, args: &[&str]) -> bool {
    Command::new(prog)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Spawn a background process with controlled stdio. The child outlives the
/// parent (nohup semantics): SIGHUP is ignored so closing the terminal does
/// not kill the player. Callers keep the handle only if they intend to wait.
pub fn spawn_detached(
    prog: &str,
    args: &[String],
    stdout: Stdio,
    stderr: Stdio,
) -> std::io::Result<Child> {
    let mut cmd = Command::new(prog);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(stdout)
        .stderr(stderr);
    #[cfg(unix)]
    unsafe {
        use std::os::unix::process::CommandExt;
        cmd.pre_exec(|| {
            libc::signal(libc::SIGHUP, libc::SIG_IGN);
            Ok(())
        });
    }
    cmd.spawn()
}

/// Reap a detached child in the background so it does not become a zombie.
pub fn reap(mut c: Child) {
    std::thread::spawn(move || {
        let _ = c.wait();
    });
}

/// Run `f` over `jobs` with at most `n` at a time. Exits the process when a
/// job reports an interrupt (rc >= 130). Updates `done`/`failed` and returns
/// the successful results.
pub fn run_batch<T, R, F>(
    jobs: &[T],
    n: usize,
    total: usize,
    done: &mut usize,
    failed: &mut usize,
    f: F,
) -> Vec<R>
where
    T: Sync,
    R: Send,
    F: Fn(&T) -> (Option<R>, i32) + Sync,
{
    let mut out = Vec::new();
    for batch in jobs.chunks(n.max(1)) {
        let joined: Vec<std::thread::Result<(Option<R>, i32)>> = std::thread::scope(|s| {
            let handles: Vec<_> = batch.iter().map(|job| s.spawn(|| f(job))).collect();
            handles.into_iter().map(|h| h.join()).collect()
        });
        for res in joined {
            *done += 1;
            match res {
                Ok((Some(r), rc)) => {
                    if rc >= 130 {
                        std::process::exit(rc);
                    }
                    if rc == 0 {
                        out.push(r);
                    } else {
                        *failed += 1;
                    }
                }
                Ok((None, rc)) => {
                    // A skipped job (None) is a failure when it says so.
                    if rc != 0 {
                        *failed += 1;
                    }
                }
                Err(_) => *failed += 1,
            }
        }
        ui::progress(*done, total);
    }
    out
}
