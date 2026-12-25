// HTTP transport. curl is the transport (also needed for downloads, probes
// and headers) instead of a TLS stack: identical redirect, header and range
// behavior, one process per request, arguments passed as a list (never a
// shell string).

use std::io::{Read, Write};
use std::process::{Command, Output, Stdio};

pub fn is_http_url(s: &str) -> bool {
    s.starts_with("http://") || s.starts_with("https://")
}

#[derive(Clone, Default)]
pub struct Http {
    pub curl: String,
}

impl Http {
    pub fn new() -> Self {
        Http {
            curl: std::env::var("VICINE_CURL").unwrap_or_else(|_| "curl".into()),
        }
    }

    fn cmd(&self, args: &[&str]) -> Command {
        let mut c = Command::new(&self.curl);
        c.arg("--connect-timeout").arg("4");
        for a in args {
            c.arg(a);
        }
        c
    }

    fn run(&self, args: &[&str]) -> Output {
        self.cmd(args)
            .stdin(Stdio::null())
            .output()
            .unwrap_or_else(|e| crate::ui::die(&format!("cannot run {}: {e}", self.curl)))
    }

    fn stdout(out: Output) -> String {
        let s = String::from_utf8_lossy(&out.stdout).into_owned();
        s.trim_end_matches('\n').to_string()
    }

    /// `curl -sf`: body on success, Err on any HTTP or transport error.
    pub fn get(&self, url: &str, referer: Option<&str>, max_time: u32) -> Result<String, ()> {
        let mt = max_time.to_string();
        let mut args = vec!["-sf", "--max-time", &mt];
        if let Some(r) = referer {
            args.push("-e");
            args.push(r);
        }
        args.push(url);
        let out = self.run(&args);
        if out.status.success() {
            Ok(Self::stdout(out))
        } else {
            Err(())
        }
    }

    /// `curl -sL` with an optional UA and Referer; body only.
    pub fn get_raw(
        &self,
        url: &str,
        ua: Option<&str>,
        referer: Option<&str>,
        max_time: u32,
    ) -> Result<String, ()> {
        let mt = max_time.to_string();
        let mut args = vec!["-sL", "--max-time", &mt];
        if let Some(u) = ua {
            args.push("-A");
            args.push(u);
        }
        if let Some(r) = referer {
            args.push("-e");
            args.push(r);
        }
        args.push(url);
        let out = self.run(&args);
        if out.status.success() {
            Ok(Self::stdout(out))
        } else {
            Err(())
        }
    }

    /// `curl -sL -A ua -w '\n%{http_code}'` -> (body, status).
    pub fn get_raw_status(&self, url: &str, ua: &str, max_time: u32) -> (String, u32) {
        let mt = max_time.to_string();
        let args = [
            "-sL",
            "-A",
            ua,
            "--max-time",
            &mt,
            "-w",
            "\n%{http_code}",
            url,
        ];
        let out = self.run(&args);
        let raw = String::from_utf8_lossy(&out.stdout).into_owned();
        match raw.rfind('\n') {
            Some(i) => (
                raw[..i].trim_end_matches('\n').to_string(),
                raw[i + 1..].trim().parse().unwrap_or(0),
            ),
            None => (raw, 0),
        }
    }

    /// 1-byte range probe: the HTTP status, if the request ran at all.
    pub fn probe_code(&self, url: &str, referer: Option<&str>, max_time: u32) -> Option<u32> {
        let mt = max_time.to_string();
        let mut args = vec![
            "-sSI",
            "-o",
            if cfg!(windows) { "NUL" } else { "/dev/null" },
            "-w",
            "%{http_code}",
            "-r",
            "0-0",
            "--max-time",
            &mt,
        ];
        if let Some(r) = referer {
            args.push("-e");
            args.push(r);
        }
        args.push(url);
        let out = self.run(&args);
        String::from_utf8_lossy(&out.stdout).trim().parse().ok()
    }

    /// First bytes of the body via a byte range, no failure handling. Reads
    /// at most `limit` bytes: a server that ignores Range must not put a whole
    /// movie in memory.
    pub fn body_range(&self, url: &str, range: &str, max_time: u32, limit: u64) -> Vec<u8> {
        let mt = max_time.to_string();
        let mut child = match self
            .cmd(&["-sL", "-r", range, "--max-time", &mt, url])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        {
            Ok(c) => c,
            Err(_) => return Vec::new(),
        };
        let mut out = Vec::new();
        if let Some(stdout) = child.stdout.as_mut() {
            let _ = stdout.take(limit).read_to_end(&mut out);
        }
        let _ = child.kill();
        let _ = child.wait();
        out
    }

    /// Follow HEAD redirects and return the last Location header.
    pub fn location(&self, url: &str, max_time: u32) -> Option<String> {
        let mt = max_time.to_string();
        let args = ["-sIL", "--max-time", &mt, url];
        let out = self.run(&args);
        let text = String::from_utf8_lossy(&out.stdout);
        text.lines()
            .rfind(|l| l.to_ascii_lowercase().starts_with("location:"))
            .map(|l| l[9..].trim().to_string())
    }

    /// `curl -sfL -r 0-0`: did the range request succeed?
    pub fn range_ok(&self, url: &str, referer: Option<&str>, max_time: u32) -> bool {
        let mt = max_time.to_string();
        let mut args = vec![
            "-sfL",
            "-r",
            "0-0",
            "-o",
            if cfg!(windows) { "NUL" } else { "/dev/null" },
            "--max-time",
            &mt,
        ];
        if let Some(r) = referer {
            args.push("-e");
            args.push(r);
        }
        args.push(url);
        self.run(&args).status.success()
    }

    /// `curl -sfL -r 0-0 -w '%{http_code}'`: the status code of a followed
    /// 1-byte range request (printed even when `-f` fails the transfer).
    pub fn probe_code_follow(
        &self,
        url: &str,
        referer: Option<&str>,
        max_time: u32,
    ) -> Option<u32> {
        let mt = max_time.to_string();
        let mut args = vec![
            "-sfL",
            "-r",
            "0-0",
            "-o",
            if cfg!(windows) { "NUL" } else { "/dev/null" },
            "--max-time",
            &mt,
            "-w",
            "%{http_code}",
        ];
        if let Some(r) = referer {
            args.push("-e");
            args.push(r);
        }
        args.push(url);
        let out = self.run(&args);
        String::from_utf8_lossy(&out.stdout).trim().parse().ok()
    }

    /// Streaming download to a file with a progress bar. Returns the exit
    /// code (128+signal when interrupted, like the shell's `$?`).
    pub fn download_to(&self, url: &str, referer: Option<&str>, out: &std::path::Path) -> i32 {
        let mut c = self.cmd(&[
            "-fL",
            "--speed-time",
            "60",
            "--speed-limit",
            "1024",
            "--progress-bar",
            "-o",
        ]);
        c.arg(out);
        if let Some(r) = referer {
            c.arg("-e").arg(r);
        }
        c.arg(url);
        c.stdin(Stdio::null());
        match c.status() {
            Ok(st) => crate::proc::status_code(st),
            Err(_) => 127,
        }
    }
}

/// Read one line from stdin (used by the y/N prompts).
pub fn read_line() -> String {
    read_line_opt().unwrap_or_default()
}

/// One line, or None at end of input.
pub fn read_line_opt() -> Option<String> {
    let mut s = String::new();
    match std::io::stdin().read_line(&mut s) {
        Ok(0) | Err(_) => None,
        Ok(_) => Some(s.trim_end_matches(['\n', '\r']).to_string()),
    }
}

/// Write text to a child's stdin.
pub fn feed_stdin(child: &mut std::process::Child, input: &str) {
    if let Some(mut si) = child.stdin.take() {
        let _ = si.write_all(input.as_bytes());
    }
}
