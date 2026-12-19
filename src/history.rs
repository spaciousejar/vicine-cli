// Watch history: one tab-separated row per title, deduplicated by slug,
// updated under a flock so concurrent terminals don't lose rows.

use crate::ui;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Row {
    pub slug: String,
    pub title: String,
    pub kind: String,
    pub season: String,
    pub ep: String,
}

impl Row {
    pub fn from_line(line: &str) -> Row {
        let mut it = line.splitn(5, '\t');
        Row {
            slug: it.next().unwrap_or("").to_string(),
            title: it.next().unwrap_or("").to_string(),
            kind: it.next().unwrap_or("").to_string(),
            season: it.next().unwrap_or("").to_string(),
            ep: it.next().unwrap_or("").to_string(),
        }
    }

    pub fn to_line(&self) -> String {
        format!(
            "{}\t{}\t{}\t{}\t{}\n",
            self.slug,
            self.title.replace(['\t', '\n'], " "),
            self.kind,
            self.season,
            self.ep
        )
    }
}

pub fn read_rows(path: &Path) -> Vec<Row> {
    fs::read_to_string(path)
        .map(|s| s.lines().map(Row::from_line).collect())
        .unwrap_or_default()
}

static SEQ: AtomicU64 = AtomicU64::new(0);

fn unique(base: &Path, tag: &str) -> PathBuf {
    let n = SEQ.fetch_add(1, Ordering::Relaxed);
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(0);
    let name = format!(
        "{}.{}.{}.{}.{}",
        base.file_name()
            .map(|f| f.to_string_lossy())
            .unwrap_or_default(),
        tag,
        std::process::id(),
        n,
        nanos
    );
    base.with_file_name(name)
}

/// Exclusive cross-process lock on `<histfile>.lock`. flock belongs to the
/// open file description and the kernel drops it when the process dies, so
/// there is no pid to reuse, no stale lock to break, and no window where a
/// waiter can remove a live holder's lock.
struct Lock {
    _file: File,
}

impl Lock {
    fn acquire(histfile: &Path) -> Option<Lock> {
        let path = PathBuf::from(format!("{}.lock", histfile.display()));
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(&path)
            .ok()?;
        let fd = file.as_raw_fd();
        for _ in 0..100 {
            if unsafe { libc::flock(fd, libc::LOCK_EX | libc::LOCK_NB) } == 0 {
                return Some(Lock { _file: file });
            }
            if std::io::Error::last_os_error().kind() != std::io::ErrorKind::WouldBlock {
                return None;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        None
    }
}

/// Record the last watched position. Returns false when the write failed.
pub fn update_history(
    histfile: &Path,
    slug: &str,
    title: &str,
    kind: &str,
    season: &str,
    ep: &str,
) -> bool {
    let slug: String = slug
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    if slug.is_empty() {
        return true;
    }
    if let Some(dir) = histfile.parent() {
        let _ = fs::create_dir_all(dir);
    }
    let Some(_lock) = Lock::acquire(histfile) else {
        ui::warn(&format!(
            "Could not lock watch history: {}",
            histfile.display()
        ));
        return false;
    };
    let stage = unique(histfile, "tmp");
    let kept: Vec<String> = fs::read_to_string(histfile)
        .map(|s| {
            s.lines()
                .filter(|l| l.split('\t').next().unwrap_or("") != slug)
                .map(|l| format!("{l}\n"))
                .collect()
        })
        .unwrap_or_default();
    let row = Row {
        slug: slug.clone(),
        title: title.to_string(),
        kind: kind.to_string(),
        season: season.to_string(),
        ep: ep.to_string(),
    };
    let mut content = kept.concat();
    content.push_str(&row.to_line());
    let wrote = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&stage)
        .and_then(|mut f| f.write_all(content.as_bytes()))
        .is_ok()
        && fs::rename(&stage, histfile).is_ok();
    if !wrote {
        let _ = fs::remove_file(&stage);
        ui::warn(&format!(
            "Could not update watch history: {}",
            histfile.display()
        ));
    }
    wrote
}

/// Truncate the history under the same lock its writers take, so a download
/// finishing at the same moment cannot write the rows back.
pub fn clear_history(histfile: &Path) -> bool {
    let Some(_lock) = Lock::acquire(histfile) else {
        ui::warn(&format!(
            "Could not lock watch history: {}",
            histfile.display()
        ));
        return false;
    };
    fs::write(histfile, "").is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir() -> PathBuf {
        let d = std::env::temp_dir().join(format!(
            "vicine-rs-hist-{}-{}",
            std::process::id(),
            SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn concurrent_updates_keep_every_row() {
        let dir = temp_dir();
        let hist = dir.join("history");
        let mut handles = Vec::new();
        for i in 0..8 {
            let h = hist.clone();
            handles.push(std::thread::spawn(move || {
                update_history(
                    &h,
                    &format!("slug{i}"),
                    &format!("Title {i}"),
                    "movie",
                    "0",
                    "0",
                );
            }));
        }
        for h in handles {
            h.join().unwrap();
        }
        let rows = read_rows(&hist);
        assert_eq!(rows.len(), 8, "{rows:?}");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn second_lock_waits_for_the_first() {
        let dir = temp_dir();
        let hist = dir.join("history");
        let first = Lock::acquire(&hist).unwrap();
        let p = hist.clone();
        let waiter = std::thread::spawn(move || drop(Lock::acquire(&p).unwrap()));
        std::thread::sleep(Duration::from_millis(250));
        assert!(!waiter.is_finished(), "the second lock must wait");
        drop(first);
        waiter.join().unwrap();
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn same_slug_is_deduplicated() {
        let dir = temp_dir();
        let hist = dir.join("history");
        update_history(&hist, "slug", "Old", "series", "1", "2");
        update_history(&hist, "slug", "New", "series", "1", "3");
        let rows = read_rows(&hist);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].title, "New");
        assert_eq!(rows[0].ep, "3");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn tabs_in_titles_cannot_forge_rows() {
        let dir = temp_dir();
        let hist = dir.join("history");
        update_history(
            &hist,
            "slug",
            "Bad\tTitle\nInjected\tRow",
            "movie",
            "0",
            "0",
        );
        let rows = read_rows(&hist);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].title, "Bad Title Injected Row");
        let _ = fs::remove_dir_all(&dir);
    }
}
