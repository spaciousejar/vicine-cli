// Terminal UI: colored messages, menus (fzf/rofi/dmenu/custom) and pickers.

use std::io::{IsTerminal, Write};
use std::process::{Command, Stdio};

pub const C_RESET: &str = "\x1b[0m";
pub const C_BOLD: &str = "\x1b[1m";
pub const C_DIM: &str = "\x1b[2m";
pub const C_RED: &str = "\x1b[1;31m";
pub const C_GREEN: &str = "\x1b[1;32m";
pub const C_YELLOW: &str = "\x1b[1;33m";
pub const C_BLUE: &str = "\x1b[1;34m";
pub const C_CYAN: &str = "\x1b[1;36m";
pub const C_WHITE: &str = "\x1b[1;37m";
pub const C_GRAY: &str = "\x1b[2;37m";

pub fn color_on() -> bool {
    std::io::stdout().is_terminal()
}

/// A color code, or "" when stdout is not a terminal.
pub fn col(code: &'static str) -> &'static str {
    if color_on() {
        code
    } else {
        ""
    }
}

pub fn die(msg: &str) -> ! {
    eprintln!("\x1b[2K\r{}  x {}{}", col(C_RED), msg, col(C_RESET));
    std::process::exit(1);
}

pub fn info(msg: &str) {
    println!("\x1b[2K\r{}  :: {}{}", col(C_BLUE), msg, col(C_RESET));
}

pub fn warn(msg: &str) {
    println!("\x1b[2K\r{}  :: {}{}", col(C_YELLOW), msg, col(C_RESET));
}

pub fn ok(msg: &str) {
    println!("\x1b[2K\r{}  ✓ {}{}", col(C_GREEN), msg, col(C_RESET));
}

pub fn hr(n: usize) -> String {
    "─".repeat(n)
}

#[derive(Clone)]
pub struct MenuCfg {
    pub program: String,
    pub extra: Vec<String>,
    pub multi: Vec<String>,
}

/// Split a shell-style flag string on whitespace.
pub fn split_flags(s: &str) -> Vec<String> {
    s.split_whitespace().map(str::to_string).collect()
}

/// Run the configured menu program over `input`; the chosen text, or None.
pub fn menu(cfg: &MenuCfg, prompt: &str, extra: &[String], input: &str) -> Option<String> {
    let mut args: Vec<String> = Vec::new();
    match cfg.program.as_str() {
        "fzf" => {
            args.extend(["--reverse", "--cycle", "--prompt"].map(str::to_string));
            args.push(prompt.to_string());
            args.extend(extra.iter().cloned());
            args.extend(cfg.extra.iter().cloned());
        }
        "rofi" => {
            args.extend(["-sort", "-dmenu", "-i", "-p"].map(str::to_string));
            args.push(prompt.to_string());
            args.extend(extra.iter().cloned());
            args.extend(cfg.extra.iter().cloned());
        }
        "dmenu" => {
            args.extend(["-l", "20", "-p"].map(str::to_string));
            args.push(prompt.to_string());
            args.extend(cfg.extra.iter().cloned());
        }
        _ => {
            args.extend(cfg.extra.iter().cloned());
            args.push(prompt.to_string());
        }
    }
    let child = Command::new(&cfg.program)
        .args(&args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn();
    let Ok(mut child) = child else { return None };
    if let Some(mut si) = child.stdin.take() {
        let _ = si.write_all(input.as_bytes());
    }
    let out = child.wait_with_output().ok()?;
    // A non-zero exit is a cancel (fzf/rofi/dmenu use 1 or 130). An empty
    // pick from a successful menu is still a pick.
    if !out.status.success() {
        return None;
    }
    Some(
        String::from_utf8_lossy(&out.stdout)
            .trim_end_matches('\n')
            .to_string(),
    )
}

fn count_nonempty(input: &str) -> usize {
    input.lines().filter(|l| !l.is_empty()).count()
}

fn nth_line(input: &str, n: usize) -> Option<String> {
    input
        .lines()
        .filter(|l| !l.is_empty())
        .nth(n)
        .map(str::to_string)
}

/// Pick from a list: `-n` takes the nth row (validated), otherwise a menu.
pub fn picker(
    cfg: &MenuCfg,
    select_nth: Option<&str>,
    prompt: &str,
    extra: &[String],
    input: &str,
) -> Option<String> {
    if let Some(nth) = select_nth {
        let Ok(n) = nth.parse::<usize>() else {
            die(&format!("Selection must be a non-negative integer: {nth}"));
        };
        let count = count_nonempty(input);
        if n >= count {
            die(&format!(
                "Selection {n} out of range (0-{})",
                count.saturating_sub(1)
            ));
        }
        return nth_line(input, n);
    }
    menu(cfg, prompt, extra, input)
}

/// "best" plus the qualities given, or the default ladder when empty.
pub fn pick_quality_menu(cfg: &MenuCfg, prompt: &str, list: &str) -> Option<String> {
    let list = if list.trim().is_empty() {
        "480p\n720p\n1080p\n2160p".to_string()
    } else {
        list.to_string()
    };
    menu(cfg, prompt, &[], &format!("best\n{list}")).filter(|s| !s.is_empty())
}

/// "<row>  <item>" lines, 1-based (the row is what callers map back).
pub fn numbered(input: &str) -> String {
    input
        .lines()
        .filter(|l| !l.is_empty())
        .enumerate()
        .map(|(i, l)| format!("{}  {}", i + 1, l))
        .collect::<Vec<_>>()
        .join("\n")
}

pub fn numbered_menu(cfg: &MenuCfg, prompt: &str, input: &str) -> Option<String> {
    menu(cfg, prompt, &[], &numbered(input))
}

/// "[####      ] done/total (P%)" tally for bulk downloads.
pub fn progress(done: usize, total: usize) {
    if total == 0 {
        return;
    }
    let pct = done * 100 / total;
    let fill = done * 20 / total;
    info(&format!(
        "[{}{}] {done}/{total} ({pct}%)",
        "#".repeat(fill),
        " ".repeat(20 - fill)
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn menu_cancel_is_none_and_empty_pick_is_some() {
        let dir = crate::test_support::temp_dir("menu");
        let cfg = |name: &str, code: i32| MenuCfg {
            program: crate::test_support::stub(
                &dir,
                name,
                &format!("#!/bin/sh\ncat >/dev/null\nexit {code}\n"),
            )
            .display()
            .to_string(),
            extra: Vec::new(),
            multi: Vec::new(),
        };
        assert_eq!(menu(&cfg("cancel", 130), "p: ", &[], "a\nb"), None);
        assert_eq!(
            menu(&cfg("empty", 0), "p: ", &[], "a\nb"),
            Some(String::new())
        );
        let _ = std::fs::remove_dir_all(&dir);
    }
}
