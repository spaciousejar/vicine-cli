// High-level flows: result selection, info cards, play/download menus,
// catalogue commands, history commands and the download-all body.

use crate::anime;
use crate::config::{Ctx, HICINE_BASE};
use crate::download::{dl_find, do_download};
use crate::hicine::{self, Item};
use crate::history::{self, Row};
use crate::http::read_line;
use crate::player;
use crate::text::{
    episode_variants, eps_by_request, hdec, parse_episodes, parse_links, qualities_of,
    range_bounds, sanitize, Episode, Link,
};
use crate::ui;
use crate::ui::col;
use std::io::IsTerminal;
use std::process::Child;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Select {
    Picked(usize),
    NoResults,
    Cancelled,
}

pub fn season_menu(ctx: &Ctx, prompt: &str, extra: &[String], seasons: &[u32]) -> Option<String> {
    let lines: Vec<String> = seasons.iter().map(|s| format!("Season {s}")).collect();
    ui::menu(&ctx.menu, prompt, extra, &lines.join("\n"))
}

fn num_re() -> &'static regex::Regex {
    static R: std::sync::OnceLock<regex::Regex> = std::sync::OnceLock::new();
    R.get_or_init(|| regex::Regex::new(r"[0-9]+").unwrap())
}

fn qual_re() -> &'static regex::Regex {
    static R: std::sync::OnceLock<regex::Regex> = std::sync::OnceLock::new();
    R.get_or_init(|| regex::Regex::new(r"[0-9]+p").unwrap())
}

fn first_number(s: &str) -> Option<String> {
    num_re().find(s).map(|m| m.as_str().to_string())
}

pub fn select_item(ctx: &Ctx, items: &[Item]) -> Select {
    if items.is_empty() {
        return Select::NoResults;
    }
    if let Some(nth) = &ctx.select_nth {
        let Ok(n) = nth.parse::<usize>() else {
            ui::die(&format!("Selection must be a non-negative integer: {nth}"));
        };
        if n >= items.len() {
            ui::die(&format!(
                "Selection {n} out of range (0-{})",
                items.len() - 1
            ));
        }
        return Select::Picked(n);
    }
    if items.len() == 1 {
        return Select::Picked(0);
    }
    let lines: Vec<String> = items
        .iter()
        .enumerate()
        .map(|(i, it)| {
            let extra = if it.content_type == "series" {
                let mut parts = Vec::new();
                if !it.season.is_empty() && it.season != "null" {
                    parts.push(format!("S{}", it.season));
                }
                if !it.latest.is_empty() && it.latest != "null" {
                    parts.push(it.latest.clone());
                }
                parts.join(" ")
            } else if !it.year.is_empty() && it.year != "null" {
                it.year.clone()
            } else {
                String::new()
            };
            let e = if extra.is_empty() {
                String::new()
            } else {
                format!("  {extra}")
            };
            let title = if it.title.is_empty() {
                "Untitled"
            } else {
                &it.title
            };
            hdec(&format!("{}  {}  [{}]{}", i + 1, title, it.content_type, e))
        })
        .collect();
    let Some(sel) = ui::menu(
        &ctx.menu,
        &format!("Select ({} results): ", items.len()),
        &[],
        &lines.join("\n"),
    ) else {
        return Select::Cancelled;
    };
    let Some(idx) = sel
        .split_whitespace()
        .next()
        .and_then(|n| n.parse::<i64>().ok())
        .map(|n| n - 1)
    else {
        return Select::Cancelled;
    };
    if idx < 0 || idx as usize >= items.len() {
        return Select::Cancelled;
    }
    Select::Picked(idx as usize)
}

pub fn show_info(ctx: &Ctx, item: &Item) {
    let title = item.display_title();
    let ty = if item.content_type.is_empty() {
        "movie"
    } else {
        &item.content_type
    };
    println!();
    let pad = 50usize.saturating_sub(title.len());
    println!(
        "  {}{}{}{}{} {}{}{}",
        col(ui::C_CYAN),
        col(ui::C_BOLD),
        title,
        " ".repeat(pad),
        col(ui::C_RESET),
        col(ui::C_DIM),
        ty,
        col(ui::C_RESET)
    );
    println!("  {}{}{}", col(ui::C_DIM), ui::hr(50), col(ui::C_RESET));
    println!();

    if !item.links.is_empty() {
        println!();
        println!("  {}Available:{}", col(ui::C_DIM), col(ui::C_RESET));
        for l in parse_links(&item.links) {
            let qual = qual_re()
                .find(&l.desc)
                .map(|m| m.as_str().to_string())
                .unwrap_or_else(|| "alt".into());
            println!(
                "    {}▶{} {:<12} {}{}{}",
                col(ui::C_GREEN),
                col(ui::C_RESET),
                qual,
                col(ui::C_DIM),
                l.size,
                col(ui::C_RESET)
            );
        }
    }

    for sn in item.season_numbers() {
        if let Some(text) = item.season(sn) {
            let label = if text.starts_with("Season ") {
                "archive".to_string()
            } else {
                format!("{} episodes", parse_episodes(text, &ctx.quality).len())
            };
            println!();
            println!(
                "  {}Season {sn}{} {}({label}){}",
                col(ui::C_CYAN),
                col(ui::C_RESET),
                col(ui::C_DIM),
                col(ui::C_RESET)
            );
        }
    }
    println!();
}

fn qualities_in_desc(links: &[Link]) -> Vec<String> {
    let mut set = std::collections::BTreeSet::new();
    for l in links {
        for m in qual_re().find_iter(&l.desc) {
            set.insert(m.as_str().to_string());
        }
    }
    set.into_iter().collect()
}

fn resolution_of(desc: &str) -> u64 {
    qual_re()
        .find(desc)
        .map(|m| m.as_str().trim_end_matches('p').parse().unwrap_or(0))
        .unwrap_or(0)
}

/// Parsed link rows -> resolved stream URL, walking candidates until one
/// serves actual media. Requested quality first, then best resolution.
pub fn movie_playable(ctx: &Ctx, links: &[Link], quality: &str) -> Option<String> {
    let mut cands: Vec<(i32, i64, String)> = links
        .iter()
        .map(|l| {
            let r = resolution_of(&l.desc) as i64;
            let m = if quality != "best" && l.desc.to_lowercase().contains(&quality.to_lowercase())
            {
                0
            } else {
                1
            };
            (m, 9999 - r, l.url.clone())
        })
        .collect();
    cands.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)).then(a.2.cmp(&b.2)));
    let urls: Vec<String> = cands.into_iter().map(|c| c.2).take(3).collect();
    let mut fallback: Option<String> = None;
    for (i, u) in urls.iter().enumerate() {
        if i > 0 {
            ui::warn(&format!("Trying next source ({}/{})...", i + 1, urls.len()));
        }
        let Some(mr) = hicine::resolve_stream_url(&ctx.http, u) else {
            continue;
        };
        let mut code = ctx.http.probe_code_follow(&mr, None, 6);
        if code == Some(429) {
            std::thread::sleep(std::time::Duration::from_secs(1));
            code = ctx.http.probe_code_follow(&mr, None, 6);
        }
        if matches!(code, Some(200) | Some(206)) {
            return Some(mr);
        }
        if matches!(code, Some(401) | Some(403) | Some(404) | Some(410)) {
            ui::warn(&format!(
                "Source rejected the link (HTTP {}).",
                code.unwrap_or(0)
            ));
            continue;
        }
        if matches!(
            code,
            Some(429) | Some(500) | Some(502) | Some(503) | Some(504)
        ) {
            if fallback.is_none() {
                fallback = Some(mr.clone());
            }
            continue;
        }
        let body = ctx.http.body_range(&mr, "0-31", 6, 64);
        let body: String = String::from_utf8_lossy(&body)
            .chars()
            .filter(|c| !matches!(c, '\0' | '\n' | '\t' | '\r' | ' '))
            .collect::<String>()
            .to_lowercase();
        if body.is_empty() {
            ui::warn("Source unreachable — next quality.");
            continue;
        }
        if body.starts_with("<!doc")
            || body.starts_with("<html")
            || body.starts_with("<?xml")
            || body.starts_with('{')
            || body.starts_with('[')
        {
            ui::warn("Source is a page, not media — next quality.");
            continue;
        }
        if body.starts_with("accessdenied")
            || body.starts_with("notfound")
            || body.starts_with("forbidden")
        {
            ui::warn("Source rejected the link — next quality.");
            continue;
        }
        if fallback.is_none() {
            fallback = Some(mr);
        }
    }
    fallback
}

fn next_existing(ep_list: &[Episode], cur: u64) -> Option<u64> {
    ep_list.iter().find(|e| e.num > cur).map(|e| e.num)
}

fn prev_existing(ep_list: &[Episode], cur: u64) -> Option<u64> {
    ep_list
        .iter()
        .filter(|e| e.num < cur)
        .map(|e| e.num)
        .next_back()
}

fn wait_prev(prev: &mut Option<Child>) {
    if let Some(mut c) = prev.take() {
        let _ = c.wait();
    }
}

pub fn episode_loop(
    ctx: &mut Ctx,
    item: &Item,
    mut ep_list: Vec<Episode>,
    mut cur_ep: u64,
    mut sn: u32,
    mut range_end: Option<u64>,
    season_text: &str,
) -> i32 {
    let title = item.display_title();
    let mut slug = item.url_slug.clone();
    let mut prev: Option<Child> = None;
    let mut rc: i32 = 1;
    let mut failed = 0i32;
    loop {
        let total = ep_list.last().map(|e| e.num).unwrap_or(0);
        let first = ep_list.first().map(|e| e.num).unwrap_or(1);
        let Some(ep) = ep_list.iter().find(|e| e.num == cur_ep).cloned() else {
            rc = 1;
            break;
        };
        let candidates = {
            let v = episode_variants(season_text, cur_ep, &ctx.quality);
            if v.is_empty() {
                vec![ep.clone()]
            } else {
                v
            }
        };
        let mut resolved: Option<String> = None;
        let mut fallback: Option<(String, Episode)> = None;
        let mut picked = ep.clone();
        for (i, cand) in candidates.iter().enumerate() {
            if i > 0 {
                ui::warn(&format!(
                    "Trying next quality ({}/{})...",
                    i + 1,
                    candidates.len()
                ));
            }
            let Some(mr) = hicine::resolve_stream_url(&ctx.http, &cand.url) else {
                continue;
            };
            if mr.contains("googleusercontent.com") {
                resolved = Some(mr);
                picked = cand.clone();
                break;
            }
            let mut code = ctx.http.probe_code_follow(&mr, None, 6);
            if code == Some(429) {
                std::thread::sleep(std::time::Duration::from_secs(2));
                code = ctx.http.probe_code_follow(&mr, None, 6);
            }
            if matches!(code, Some(200) | Some(206)) {
                resolved = Some(mr);
                picked = cand.clone();
                break;
            }
            if matches!(code, Some(401) | Some(403) | Some(404) | Some(410)) {
                ui::warn(&format!(
                    "Source rejected the link (HTTP {}).",
                    code.unwrap_or(0)
                ));
                continue;
            }
            if matches!(
                code,
                Some(429) | Some(500) | Some(502) | Some(503) | Some(504)
            ) {
                if fallback.is_none() {
                    fallback = Some((mr.clone(), cand.clone()));
                }
                continue;
            }
            let body = ctx.http.body_range(&mr, "0-31", 6, 64);
            let body: String = String::from_utf8_lossy(&body)
                .chars()
                .filter(|c| !matches!(c, '\0' | '\n' | '\t' | '\r' | ' '))
                .collect::<String>()
                .to_lowercase();
            if body.is_empty() {
                ui::warn("Source unreachable — next quality.");
                continue;
            }
            if body.starts_with("<!doc")
                || body.starts_with("<html")
                || body.starts_with("<?xml")
                || body.starts_with('{')
                || body.starts_with('[')
                || body.starts_with("accessdenied")
                || body.starts_with("notfound")
                || body.starts_with("forbidden")
            {
                ui::warn("Source is a page, not media — next quality.");
                continue;
            }
            if fallback.is_none() {
                fallback = Some((mr, cand.clone()));
            }
        }
        let (resolved, picked) = match resolved {
            Some(r) => (r, picked),
            None => match fallback {
                Some(v) => v,
                None => {
                    ui::warn("No playable source for this episode. Try another quality (-q) or retry later.");
                    break;
                }
            },
        };
        wait_prev(&mut prev);
        let name = format!(
            "Episode {} ({}{})",
            picked.num,
            picked.quality,
            if picked.size.is_empty() {
                String::new()
            } else {
                format!(", {}", picked.size)
            }
        );
        if ctx.player_function == "download" {
            ui::info(&format!("Downloading ep {cur_ep}/{total}: {title}"));
        } else {
            ui::info(&format!("Playing ep {cur_ep}/{total}: {title}"));
        }
        let outcome = player::play_url(ctx, &resolved, &format!("{title} - {name}"), None);
        rc = outcome.rc;
        prev = outcome.child;

        if ctx.player_function == "download" {
            if rc >= 130 {
                std::process::exit(rc);
            }
            if rc == 0 {
                history::update_history(
                    &ctx.histfile,
                    &slug,
                    &title,
                    "series",
                    &sn.to_string(),
                    &cur_ep.to_string(),
                );
            } else {
                failed = 1;
            }
            if let Some(end) = range_end {
                if cur_ep < end {
                    match next_existing(&ep_list, cur_ep) {
                        Some(n) => {
                            cur_ep = n;
                            continue;
                        }
                        None => {
                            if let Some(c) = prev.take() {
                                crate::proc::reap(c);
                            }
                            return if failed != 0 { 1 } else { rc };
                        }
                    }
                }
            }
            if let Some(c) = prev.take() {
                crate::proc::reap(c);
            }
            return if failed != 0 { 1 } else { rc };
        }

        if slug.is_empty() {
            slug = item.url_slug.clone();
        }
        if !slug.is_empty() {
            history::update_history(
                &ctx.histfile,
                &slug,
                &title,
                "series",
                &sn.to_string(),
                &cur_ep.to_string(),
            );
        }
        if ctx.exit_after() {
            std::process::exit(rc);
        }
        if let Some(end) = range_end {
            if cur_ep < end {
                match next_existing(&ep_list, cur_ep) {
                    Some(n) => {
                        cur_ep = n;
                        continue;
                    }
                    None => break,
                }
            } else {
                range_end = None;
            }
        }

        let sc = item.season_count();
        let mut opts: Vec<String> = vec!["replay".into()];
        if cur_ep > first {
            opts.push("previous".into());
        }
        if cur_ep < total {
            opts.push("next".into());
        }
        opts.extend(["select", "change_season", "change_quality", "quit"].map(str::to_string));
        if sc <= 1 {
            opts.retain(|o| o != "change_season");
        }
        let Some(ctrl) = ui::menu(
            &ctx.menu,
            &format!("Playing ep {cur_ep}/{total}: {title}... "),
            &[],
            &opts.join("\n"),
        ) else {
            break;
        };
        match ctrl.as_str() {
            "next" => {
                if let Some(n) = next_existing(&ep_list, cur_ep) {
                    cur_ep = n;
                }
            }
            "previous" => {
                if let Some(n) = prev_existing(&ep_list, cur_ep) {
                    cur_ep = n;
                }
            }
            "replay" => {}
            "select" => {
                let lines: Vec<String> = ep_list
                    .iter()
                    .map(|e| format!("{:<12}  {}  {}", format!("Ep {}", e.num), e.quality, e.size))
                    .collect();
                if let Some(pick) = ui::menu(&ctx.menu, "Select episode: ", &[], &lines.join("\n"))
                {
                    if let Some(n) = first_number(&pick) {
                        if let Ok(n) = n.parse::<u64>() {
                            if ep_list.iter().any(|e| e.num == n) {
                                cur_ep = n;
                            }
                        }
                    }
                }
            }
            "change_quality" => {
                if let Some(text) = item.season(sn) {
                    let qq = qualities_of(text);
                    if let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality: ", &qq.join("\n")) {
                        ctx.quality = q;
                    }
                    ep_list = parse_episodes(text, &ctx.quality);
                }
            }
            "change_season" => {
                let seasons = item.season_numbers();
                if let Some(pick) = season_menu(ctx, "Switch season: ", &[], &seasons) {
                    if let Some(n) = first_number(&pick) {
                        if let Ok(n) = n.parse::<u32>() {
                            if let Some(text) = item.season(n) {
                                sn = n;
                                ep_list = parse_episodes(text, &ctx.quality);
                                if let Some(first) = ep_list.first() {
                                    cur_ep = first.num;
                                }
                            }
                        }
                    }
                }
            }
            _ => break,
        }
    }
    if let Some(c) = prev.take() {
        crate::proc::reap(c);
    }
    rc
}

/// Whole-season archives ("Season N : URL,Label,QUAL : ...").
pub fn play_season_zip(ctx: &mut Ctx, item: &Item, sn: u32) -> i32 {
    let title = item.display_title();
    let slug = item.url_slug.clone();
    if item.season_zip.is_empty() {
        return 1;
    }
    let prefix = format!("Season {sn} : ");
    let Some(line) = item.season_zip.lines().find(|l| l.starts_with(&prefix)) else {
        return 1;
    };
    let variants: Vec<String> = line[prefix.len()..]
        .split(" : ")
        .map(str::to_string)
        .collect();
    let ordered: Vec<String> = if ctx.quality != "best" {
        let matched: Vec<String> = variants
            .iter()
            .filter(|v| {
                v.rsplit(',')
                    .next()
                    .unwrap_or("")
                    .trim()
                    .eq_ignore_ascii_case(&ctx.quality)
            })
            .cloned()
            .collect();
        if !matched.is_empty() {
            let mut seen = std::collections::HashSet::new();
            matched
                .into_iter()
                .chain(variants)
                .filter(|v| seen.insert(v.clone()))
                .collect()
        } else {
            variants
        }
    } else {
        let mut seen = std::collections::HashSet::new();
        variants
            .iter()
            .last()
            .cloned()
            .into_iter()
            .chain(variants)
            .filter(|v| seen.insert(v.clone()))
            .collect()
    };

    let mut resolved = String::new();
    let mut label = String::new();
    for cand in &ordered {
        if !resolved.is_empty() {
            break;
        }
        let u = cand.split(',').next().unwrap_or("").trim();
        for attempt in 1..=3 {
            if let Some(r) = hicine::resolve_stream_url(&ctx.http, u) {
                if ctx.http.range_ok(&r, None, 30) {
                    resolved = r;
                    label = cand
                        .split_once(',')
                        .map(|x| x.1)
                        .unwrap_or("")
                        .rsplit_once(',')
                        .map(|(a, _)| a)
                        .unwrap_or("")
                        .trim()
                        .to_string();
                    break;
                }
            }
            if attempt < 3 {
                std::thread::sleep(std::time::Duration::from_secs(1));
            }
        }
    }
    if resolved.is_empty() {
        ui::warn(&format!("Failed to resolve season {sn} URL."));
        return 1;
    }
    ui::info(&format!("Playing {title} :: {label}"));
    let zspec = sanitize(&title);
    let _ = std::fs::create_dir_all(&ctx.download_dir);
    let zlabel: String = label
        .rsplit('/')
        .next()
        .unwrap_or("")
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '.' | '_' | '-'))
        .collect();
    let path = format!("{zspec}/season-{sn}/{zlabel}");
    let is_zip = resolved.ends_with(".zip") || resolved.contains(".zip?");
    if is_zip {
        ui::info(&format!(
            "Season {sn} is a ZIP archive — downloading instead of streaming."
        ));
        let rc = do_download(ctx, &resolved, &path, None, false);
        if rc == 0 {
            history::update_history(&ctx.histfile, &slug, &title, "series", &sn.to_string(), "0");
        }
        return rc;
    }
    if ctx.download_all_mode || ctx.player_function == "download" {
        return do_download(ctx, &resolved, &path, None, false);
    }
    let outcome = player::play_url(ctx, &resolved, &format!("{title} :: {label}"), None);
    let rc = outcome.rc;
    if let Some(c) = outcome.child {
        crate::proc::reap(c);
    }
    if ctx.exit_after() {
        std::process::exit(rc);
    }
    if rc == 0 {
        history::update_history(&ctx.histfile, &slug, &title, "series", &sn.to_string(), "0");
    }
    rc
}

pub fn prompt_action(ctx: &mut Ctx, item: &mut Item) -> i32 {
    let title = item.display_title();
    let slug = item.url_slug.clone();
    let mut range_end: Option<u64> = None;

    if item.is_series() {
        let sc = item.season_count();
        if sc == 0 {
            ui::warn("No season data found.");
            return 1;
        }
        let sn: u32 = if sc == 1 {
            1
        } else if let Some(mut rs) = ctx.resume_season.clone() {
            if rs.is_empty() || !rs.chars().all(|c| c.is_ascii_digit()) {
                rs.clear();
            }
            let v = if rs.is_empty() {
                1
            } else {
                rs.parse().unwrap_or(1)
            };
            ctx.resume_season = None;
            v
        } else {
            let seasons = item.season_numbers();
            let Some(pick) = season_menu(ctx, &format!("Seasons for {title}: "), &[], &seasons)
            else {
                return 1;
            };
            first_number(&pick)
                .and_then(|n| n.parse().ok())
                .unwrap_or(1)
        };
        let Some(text) = item.season(sn).map(str::to_string) else {
            ui::warn("No season data.");
            return 1;
        };
        let ep_list = parse_episodes(&text, &ctx.quality);
        if ep_list.is_empty() {
            return play_season_zip(ctx, item, sn);
        }

        let cur_ep: u64;
        match ctx.requested_eps.clone() {
            req if req.is_empty() => {
                if ep_list.len() == 1 {
                    cur_ep = ep_list[0].num;
                } else if let Some(resume) = ctx.resume_ep.clone() {
                    let ok = resume.chars().all(|c| c.is_ascii_digit())
                        && ep_list.iter().any(|e| e.num.to_string() == resume);
                    if ok {
                        cur_ep = resume.parse().unwrap_or(0);
                    } else {
                        ui::warn(&format!(
                            "Episode {resume} not available; starting from the first episode."
                        ));
                        cur_ep = ep_list[0].num;
                    }
                } else {
                    let lines: Vec<String> = ep_list
                        .iter()
                        .map(|e| {
                            format!("{:<12}  {}  {}", format!("Ep {}", e.num), e.quality, e.size)
                        })
                        .collect();
                    let Some(pick) = ui::picker(
                        &ctx.menu,
                        ctx.select_nth.as_deref(),
                        &format!("Episodes (Season {sn}): "),
                        &ctx.menu.multi,
                        &lines.join("\n"),
                    ) else {
                        return 1;
                    };
                    let mut nums: Vec<u64> = pick
                        .lines()
                        .filter_map(|l| {
                            let rest = l.strip_prefix("Ep ")?;
                            rest.chars()
                                .take_while(|c| c.is_ascii_digit())
                                .collect::<String>()
                                .parse()
                                .ok()
                        })
                        .collect();
                    nums.sort();
                    if nums.is_empty() {
                        return 1;
                    }
                    cur_ep = nums[0];
                    if nums.len() > 1 && nums[0] != *nums.last().unwrap() {
                        range_end = nums.last().copied();
                    }
                }
            }
            req if req == "-1" => {
                cur_ep = ep_list.last().map(|e| e.num).unwrap_or(0);
            }
            req if req.contains('-') => {
                let (start, mut end) = range_bounds(&req);
                if end == "-1" {
                    end = ep_list
                        .last()
                        .map(|e| e.num.to_string())
                        .unwrap_or_default();
                }
                if !ep_list.iter().any(|e| e.num.to_string() == start) {
                    ui::die(&format!("Episode {start} not found."));
                }
                if !ep_list.iter().any(|e| e.num.to_string() == end) {
                    ui::die(&format!("Episode {end} not found."));
                }
                let (Ok(s), Ok(e)) = (start.parse::<u64>(), end.parse::<u64>()) else {
                    ui::die(&format!("Episode {start} not found."));
                };
                if s > e {
                    ui::die(&format!("Invalid episode range: {s}-{e}"));
                }
                cur_ep = s;
                range_end = Some(e);
            }
            req => {
                cur_ep = req.parse().unwrap_or(0);
                if cur_ep == 0 && req != "0" {
                    ui::die(&format!("Episode {req} not released in season {sn}."));
                }
            }
        }
        if !ctx.requested_eps.is_empty() && !ep_list.iter().any(|e| e.num == cur_ep) {
            ui::die(&format!("Episode {cur_ep} not released in season {sn}."));
        }
        return episode_loop(ctx, item, ep_list, cur_ep, sn, range_end, &text);
    }
    play_movie(ctx, item, &title, &slug)
}

/// Play/download one movie and offer the replay menu.
fn play_movie(ctx: &mut Ctx, item: &Item, title: &str, slug: &str) -> i32 {
    if item.links.is_empty() {
        let q = if ctx.query.is_empty() {
            title.to_string()
        } else {
            ctx.query.clone()
        };
        return provider_chain(ctx, &q, "title has no links");
    }
    let parsed = parse_links(&item.links);
    let Some(resolved) = movie_playable(ctx, &parsed, &ctx.quality) else {
        ui::warn(&format!("No playable source for {title} right now."));
        return 1;
    };
    if ctx.player_function == "download" {
        ui::info(&format!("Downloading: {title}"));
    } else {
        ui::info(&format!("Playing: {title}"));
    }
    let outcome = player::play_url(ctx, &resolved, title, None);
    let rc = outcome.rc;
    if let Some(c) = outcome.child {
        crate::proc::reap(c);
    }
    if ctx.exit_after() {
        std::process::exit(rc);
    }
    if ctx.player_function == "download" {
        if rc >= 130 {
            std::process::exit(rc);
        }
        if rc == 0 {
            history::update_history(&ctx.histfile, slug, title, "movie", "0", "0");
        }
        return rc;
    }
    loop {
        let opts = "replay\nchange_quality\nquit";
        let Some(ctrl) = ui::menu(&ctx.menu, &format!("Movie: {title}... "), &[], opts) else {
            break;
        };
        match ctrl.as_str() {
            "replay" => {
                if let Some(r) = movie_playable(ctx, &parsed, &ctx.quality) {
                    let out = player::play_url(ctx, &r, title, None);
                    if let Some(c) = out.child {
                        crate::proc::reap(c);
                    }
                }
            }
            "change_quality" => {
                let parsed = parse_links(&item.links);
                let qs = qualities_in_desc(&parsed);
                if let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality: ", &qs.join("\n")) {
                    ctx.quality = q;
                }
                if let Some(r) = movie_playable(ctx, &parsed, &ctx.quality) {
                    let out = player::play_url(ctx, &r, title, None);
                    if let Some(c) = out.child {
                        crate::proc::reap(c);
                    }
                }
            }
            _ => break,
        }
    }
    history::update_history(&ctx.histfile, slug, title, "movie", "0", "0");
    0
}

pub fn provider_chain(ctx: &mut Ctx, query: &str, why: &str) -> i32 {
    if !ctx.info_only || ctx.download_all_mode {
        ui::warn(&format!(
            "No result on {HICINE_BASE} ({why}) — trying anime."
        ));
        ctx.backup_used = true;
        ctx.in_chain = true;
        let rc = anime::cmd_anime(ctx, query);
        ctx.pc_rc = rc;
        return rc;
    }
    ui::warn(&format!("No result on {HICINE_BASE} ({why})."));
    1
}

fn tokens(s: &str) -> Vec<String> {
    s.to_lowercase()
        .split(|c: char| !c.is_ascii_alphanumeric())
        .filter(|t| !t.is_empty())
        .map(str::to_string)
        .collect()
}

fn rank_items(items: Vec<Item>, query: &str) -> Vec<Item> {
    let qt = tokens(query);
    let qwords: Vec<&String> = qt
        .iter()
        .filter(|t| !t.chars().all(|c| c.is_ascii_digit()) && t.len() > 1)
        .collect();
    let qnums: Vec<&String> = qt
        .iter()
        .filter(|t| t.chars().all(|c| c.is_ascii_digit()))
        .collect();
    let mut scored: Vec<(Item, usize, usize, usize)> = items
        .into_iter()
        .map(|it| {
            let tt = tokens(&it.title);
            let ws = qwords
                .iter()
                .filter(|w| tt.iter().any(|x| x.as_str() == w.as_str()))
                .count();
            let ns = qnums
                .iter()
                .filter(|n| tt.iter().any(|x| x.as_str() == n.as_str()))
                .count();
            (it, ws, ns, tt.len())
        })
        .collect();
    let filtered: Vec<&(Item, usize, usize, usize)> = if !qnums.is_empty() {
        scored
            .iter()
            .filter(|(_, ws, ns, _)| *ns == qnums.len() && (qwords.is_empty() || *ws > 0))
            .collect()
    } else if !qwords.is_empty() {
        scored.iter().filter(|(_, ws, _, _)| *ws > 0).collect()
    } else {
        scored.iter().collect()
    };
    let mut chosen: Vec<(Item, usize, usize, usize)> = if !qwords.is_empty() || !qnums.is_empty() {
        filtered.into_iter().cloned().collect()
    } else {
        std::mem::take(&mut scored)
    };
    chosen.sort_by(|a, b| b.2.cmp(&a.2).then(b.1.cmp(&a.1)).then(a.3.cmp(&b.3)));
    chosen.into_iter().map(|c| c.0).collect()
}

pub struct SearchOutcome {
    pub rc: i32,
    /// Set only in info mode: -D needs the enriched item after the info card.
    pub selected: Option<Item>,
}

pub fn cmd_search(ctx: &mut Ctx, query: &str) -> SearchOutcome {
    if query.is_empty() {
        ui::die("Missing search query");
    }
    let alt = {
        let mut squeezed = String::new();
        let mut prev_space = false;
        for c in query.chars() {
            if c.is_whitespace() {
                if !prev_space {
                    squeezed.push('-');
                }
                prev_space = true;
            } else {
                squeezed.push(c);
                prev_space = false;
            }
        }
        squeezed.trim_matches('-').to_string()
    };
    let joined: String = query.chars().filter(|c| !c.is_whitespace()).collect();
    let nodigits = { num_re().replace_all(query, "").trim().to_string() };
    let mut cands = vec![query.to_string()];
    if alt != query && !alt.is_empty() {
        cands.push(alt);
    }
    if joined != query && !joined.is_empty() && Some(&joined) != cands.last() {
        cands.push(joined);
    }
    if nodigits != query && !nodigits.is_empty() {
        cands.push(nodigits);
    }

    ui::info(&format!("Searching: {query}"));
    for cand in &cands {
        if cand != query {
            ui::info(&format!("No match; retrying: {cand}"));
        }
        let Ok(v) = hicine::get_json(
            &ctx.http,
            &format!("/hapi/search?q={}&page=1", crate::text::henc(cand)),
        ) else {
            if !ctx.info_only && !ctx.download_all_mode {
                ui::die(&format!("Search failed: {HICINE_BASE} unreachable"));
            }
            let rc = provider_chain(ctx, query, "API unreachable");
            return SearchOutcome { rc, selected: None };
        };
        let items = hicine::map_list(&v, "items");
        let items = rank_items(items, query);
        if items.is_empty() {
            continue;
        }
        match select_item(ctx, &items) {
            Select::Picked(i) => {
                let mut item = items[i].clone();
                hicine::enrich_item(&ctx.http, &mut item);
                if ctx.info_only {
                    show_info(ctx, &item);
                    return SearchOutcome {
                        rc: 0,
                        selected: Some(item),
                    };
                }
                let rc = prompt_action(ctx, &mut item);
                return SearchOutcome { rc, selected: None };
            }
            // NoResults cannot happen here: the empty list was skipped above.
            Select::Cancelled | Select::NoResults => {
                return SearchOutcome {
                    rc: 0,
                    selected: None,
                }
            }
        }
    }
    let rc = provider_chain(ctx, query, "no confident match");
    if rc != 0 {
        ui::warn(&format!("No confident match for: {query}"));
    }
    SearchOutcome { rc, selected: None }
}

pub fn cmd_catalog(ctx: &mut Ctx, key: &str, label: &str, ct_filter: Option<&str>) -> i32 {
    ui::info(&format!("Loading {label}..."));
    let v = hicine::fetch(&ctx.http, "/hapi/home");
    let mut items = hicine::map_list(&v, key);
    if let Some(ct) = ct_filter {
        items.retain(|i| i.content_type == ct);
    }
    if !ctx.info_only && ctx.select_nth.is_none() && !ctx.download_all_mode {
        items.truncate(40);
    }
    let Select::Picked(i) = select_item(ctx, &items) else {
        return 0;
    };
    let mut item = items[i].clone();
    hicine::enrich_item(&ctx.http, &mut item);
    if ctx.download_all_mode {
        return download_all_item(ctx, &mut item);
    }
    if ctx.info_only {
        show_info(ctx, &item);
        0
    } else {
        prompt_action(ctx, &mut item)
    }
}

pub fn cmd_trending(ctx: &mut Ctx, arg: &str) -> i32 {
    let ct = match arg {
        "movies" => Some("movie"),
        "series" => Some("series"),
        _ => None,
    };
    let label = if arg.is_empty() {
        "trending content".to_string()
    } else {
        format!("trending {arg}")
    };
    cmd_catalog(ctx, "trending", &label, ct)
}

pub fn cmd_recent(ctx: &mut Ctx, arg: &str) -> i32 {
    let label = if arg.is_empty() {
        "recent content".to_string()
    } else {
        format!("recent {arg}")
    };
    cmd_catalog(ctx, "newEps", &label, None)
}

pub fn cmd_browse(ctx: &mut Ctx, collection: &str) -> i32 {
    if collection.is_empty() {
        ui::die("Missing collection name");
    }
    ui::info(&format!("Loading {collection}..."));
    let v = hicine::fetch(
        &ctx.http,
        &format!(
            "/hapi/browse?{}&page={}",
            ctx.browse_type,
            crate::text::henc(&ctx.browse_page.to_string())
        ),
    );
    let mut items = hicine::map_list(&v, "items");
    if collection == "anime" {
        for it in &mut items {
            it.content_type = "anime".into();
        }
    }
    items.truncate(ctx.browse_limit);
    let Select::Picked(i) = select_item(ctx, &items) else {
        return 0;
    };
    let mut item = items[i].clone();
    hicine::enrich_item(&ctx.http, &mut item);
    if ctx.download_all_mode {
        return download_all_item(ctx, &mut item);
    }
    if ctx.info_only {
        show_info(ctx, &item);
        0
    } else {
        prompt_action(ctx, &mut item)
    }
}

pub fn cmd_history(ctx: &mut Ctx) -> i32 {
    let rows = history::read_rows(&ctx.histfile);
    if rows.is_empty() {
        ui::warn("No watch history yet.");
        return 0;
    }
    let count = rows.len();
    let lines: Vec<String> = rows
        .iter()
        .enumerate()
        .map(|(i, r)| {
            let suffix = match r.kind.as_str() {
                "series" => format!("  [S{}E{}]", r.season, r.ep),
                "anime" => format!("  [Ep{}]", r.ep),
                _ => String::new(),
            };
            hdec(&format!("{}  {}{}", i + 1, r.title, suffix))
        })
        .collect();
    let Some(pick) = ui::picker(
        &ctx.menu,
        ctx.select_nth.as_deref(),
        &format!("Continue ({count}): "),
        &[],
        &lines.join("\n"),
    ) else {
        return 0;
    };
    let idx = pick
        .split_whitespace()
        .next()
        .and_then(|n| n.parse::<i64>().ok())
        .unwrap_or(0);
    if idx < 1 || idx as usize > count {
        return 0;
    }
    let entry: Row = rows[idx as usize - 1].clone();
    let resume_season = entry.season.clone();
    let resume_ep = entry.ep.clone();
    let kind = entry.kind.clone();
    let slug: String = entry
        .slug
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    if slug.is_empty() {
        return 0;
    }
    if kind == "anime" {
        if ctx.info_only {
            println!("  {}\n  Episode {}", entry.title, resume_ep);
            return 0;
        }
        return anime::anime_resume(ctx, &slug, &entry.title, &resume_ep);
    }
    let payload = hicine::fetch(&ctx.http, &format!("/hapi/t?c={slug}"));
    let ct = if kind == "series" { "series" } else { "movie" };
    let mut item = Item::from_title_payload(&payload, &slug, ct);
    ctx.resume_season = if kind == "series" {
        Some(resume_season)
    } else {
        None
    };
    ctx.resume_ep = if kind == "series" {
        Some(resume_ep)
    } else {
        None
    };
    hicine::enrich_from(&ctx.http, &mut item, payload);
    show_info(ctx, &item);
    let rc = if ctx.info_only {
        0
    } else {
        prompt_action(ctx, &mut item)
    };
    ctx.resume_season = None;
    ctx.resume_ep = None;
    rc
}

pub fn cmd_clear_history(ctx: &Ctx) -> ! {
    print!(
        "\n  {}Delete watch history at {}?{} [y/N] ",
        col(ui::C_YELLOW),
        ctx.histfile.display(),
        col(ui::C_RESET)
    );
    let _ = std::io::Write::flush(&mut std::io::stdout());
    let yn = read_line();
    if matches!(yn.as_str(), "y" | "Y" | "yes" | "YES") {
        if history::clear_history(&ctx.histfile) {
            ui::ok("History cleared.");
        } else {
            ui::warn("Could not clear history.");
        }
        std::process::exit(0);
    }
    ui::warn("Cancelled.");
    std::process::exit(0);
}

#[allow(clippy::too_many_lines)]
pub fn download_all_item(ctx: &mut Ctx, item: &mut Item) -> i32 {
    let _ = std::fs::create_dir_all(&ctx.download_dir);

    if item.is_series() {
        let sc = item.season_count();
        if sc == 0 {
            ui::die("No season data found.");
        }
        let title = item.display_title();
        let safe = sanitize(&title);
        let mut sel_seasons: Vec<u32> = Vec::new();

        if std::io::stdin().is_terminal() {
            let mut qs: std::collections::BTreeSet<String> = std::collections::BTreeSet::new();
            for qi in item.season_numbers() {
                if let Some(qt) = item.season(qi) {
                    qs.extend(qualities_of(qt));
                }
            }
            let ql: Vec<String> = qs.into_iter().collect();
            let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality to download: ", &ql.join("\n"))
            else {
                return 0;
            };
            ctx.quality = q;
            let seasons = item.season_numbers();
            let Some(sel) = season_menu(
                ctx,
                "Seasons to download (picks = those, empty = all): ",
                &ctx.menu.multi,
                &seasons,
            ) else {
                return 0;
            };
            let mut v: Vec<u32> = sel
                .lines()
                .filter_map(first_number)
                .filter_map(|n| n.parse().ok())
                .collect();
            v.sort();
            v.dedup();
            sel_seasons = v;
        }
        let season_selected = |n: u32| sel_seasons.is_empty() || sel_seasons.contains(&n);
        let all_seasons = item.season_numbers();
        let nsel = if sel_seasons.is_empty() {
            all_seasons.len()
        } else {
            sel_seasons.len()
        };

        let mut total = 0usize;
        for si in item.season_numbers() {
            if let Some(text) = item.season(si) {
                if season_selected(si) {
                    let eps = eps_by_request(
                        &parse_episodes(text, &ctx.quality),
                        |e| e.num.to_string(),
                        &ctx.requested_eps,
                    );
                    total += eps.len();
                    if eps.is_empty() && text.starts_with("Season ") {
                        total += 1;
                    }
                }
            }
        }

        let sel_label = if nsel == 1 {
            format!(
                "Season {}",
                sel_seasons
                    .first()
                    .copied()
                    .unwrap_or_else(|| *all_seasons.first().unwrap_or(&0))
            )
        } else {
            format!("{nsel} seasons")
        };
        let ep_label = if total == 1 { "episode" } else { "episodes" };
        if std::io::stdin().is_terminal() {
            print!(
                "\n  {}Download {total} {ep_label} of '{title}' ({sel_label})?{} [Y/n] ",
                col(ui::C_YELLOW),
                col(ui::C_RESET)
            );
            let _ = std::io::Write::flush(&mut std::io::stdout());
            let yn = read_line();
            if !(yn.is_empty() || yn == "y" || yn == "Y") {
                std::process::exit(0);
            }
        }

        let mut done = 0usize;
        let mut failed = 0usize;
        let mut successes: Vec<(u32, u64)> = Vec::new();
        let slug = item.url_slug.clone();
        let dl_jobs = ctx.dl_jobs;
        let quality = ctx.quality.clone();
        let mut last_ep_list: Vec<Episode> = Vec::new();

        for si in item.season_numbers() {
            let text = item.season(si).map(str::to_string);
            let mut ep_list: Vec<Episode> = match &text {
                Some(t) if season_selected(si) => parse_episodes(t, &quality),
                _ => Vec::new(),
            };
            ep_list = eps_by_request(&ep_list, |e| e.num.to_string(), &ctx.requested_eps);
            if !ep_list.is_empty() {
                last_ep_list = ep_list.clone();
                if dl_jobs > 1 {
                    let ctx_ref: &Ctx = ctx;
                    let safe_ref = safe.clone();
                    let got = crate::proc::run_batch(
                        &ep_list,
                        dl_jobs,
                        total,
                        &mut done,
                        &mut failed,
                        |ep| {
                            let Some(r) = hicine::resolve_stream_url(&ctx_ref.http, &ep.url) else {
                                ui::warn(&format!(
                                    "Episode {} (S{si}) unavailable — skipped.",
                                    ep.num
                                ));
                                return (None, 1);
                            };
                            let enum_ = format!("{:02}", ep.num);
                            let rc = do_download(
                                ctx_ref,
                                &r,
                                &format!("{safe_ref}/season-{si}/S{si}E{enum_}"),
                                None,
                                true,
                            );
                            (Some((si, ep.num)), rc)
                        },
                    );
                    successes.extend(got);
                } else {
                    let mut prefetch: Option<std::thread::JoinHandle<Option<String>>> = None;
                    for (line_no, ep) in ep_list.iter().enumerate() {
                        let r = if line_no == 0 {
                            hicine::resolve_stream_url(&ctx.http, &ep.url)
                        } else {
                            prefetch.take().and_then(|h| h.join().ok()).flatten()
                        };
                        if let Some(next) = ep_list.get(line_no + 1) {
                            let http = ctx.http.clone();
                            let url = next.url.clone();
                            prefetch = Some(std::thread::spawn(move || {
                                hicine::resolve_stream_url(&http, &url)
                            }));
                        }
                        let Some(r) = r else {
                            ui::warn(&format!(
                                "Episode {} (S{si}) unavailable — skipped.",
                                ep.num
                            ));
                            failed += 1;
                            done += 1;
                            ui::progress(done, total);
                            continue;
                        };
                        let enum_ = format!("{:02}", ep.num);
                        let rc = do_download(
                            ctx,
                            &r,
                            &format!("{safe}/season-{si}/S{si}E{enum_}"),
                            None,
                            false,
                        );
                        if rc >= 130 {
                            std::process::exit(rc);
                        }
                        if rc != 0 {
                            failed += 1;
                        } else {
                            successes.push((si, ep.num));
                        }
                        done += 1;
                        ui::progress(done, total);
                    }
                    if let Some(h) = prefetch.take() {
                        let _ = h.join();
                    }
                }
            } else if text
                .as_deref()
                .map(|t| t.starts_with("Season "))
                .unwrap_or(false)
                && season_selected(si)
            {
                let rc = play_season_zip(ctx, item, si);
                if rc >= 130 {
                    std::process::exit(rc);
                }
                if rc != 0 {
                    failed += 1;
                } else {
                    successes.push((si, 0));
                }
                done += 1;
                ui::progress(done, total);
            }
        }

        if let Some((s, e)) = successes.iter().copied().max() {
            history::update_history(
                &ctx.histfile,
                &slug,
                &title,
                "series",
                &s.to_string(),
                &e.to_string(),
            );
        }

        // Gap-fill missing anime episodes through hianime (only -b anime sets
        // contentType=anime on a hicine item).
        if sc == 1 && !last_ep_list.is_empty() && item.content_type == "anime" {
            let missing = missing_eps(ctx, &safe, &last_ep_list);
            if !missing.is_empty() {
                retry_on_hianime(ctx, &title, &missing, &quality);
                failed = missing_eps(ctx, &safe, &last_ep_list).len();
            }
        }
        if failed > 0 {
            ui::warn(&format!("{failed} episode(s) failed."));
            return 1;
        }
        return 0;
    }
    download_movie(ctx, item)
}

/// -D on a movie: download the chosen-quality file.
fn download_movie(ctx: &mut Ctx, item: &Item) -> i32 {
    let title = item.display_title();
    if item.links.is_empty() {
        ui::warn(&format!("No links on {HICINE_BASE} — nothing else to try."));
        return 1;
    }
    let mut parsed = parse_links(&item.links);
    if std::io::stdin().is_terminal() {
        let qs = qualities_in_desc(&parsed);
        let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality to download: ", &qs.join("\n"))
        else {
            return 0;
        };
        ctx.quality = q;
        parsed = parse_links(&item.links);
    }
    let Some(resolved) = movie_playable(ctx, &parsed, &ctx.quality) else {
        ui::die(&format!("No playable source for {title} right now."));
    };
    let msafe = sanitize(&title);
    let _ = std::fs::create_dir_all(&ctx.download_dir);
    let rc = do_download(ctx, &resolved, &msafe, None, false);
    if rc >= 130 {
        std::process::exit(rc);
    }
    if rc != 0 {
        ui::warn("download failed.");
        return 1;
    }
    history::update_history(&ctx.histfile, &item.url_slug, &title, "movie", "0", "0");
    0
}

fn ep_base(ctx: &Ctx, safe: &str, num: u64) -> std::path::PathBuf {
    ctx.download_dir
        .join(safe)
        .join("season-1")
        .join(format!("S1E{num:02}"))
}

fn missing_eps(ctx: &Ctx, safe: &str, eps: &[Episode]) -> Vec<u64> {
    eps.iter()
        .filter(|ep| dl_find(&ep_base(ctx, safe, ep.num)).is_none())
        .map(|ep| ep.num)
        .collect()
}

/// Retry the missing episodes on hianime (exact title match first).
fn retry_on_hianime(ctx: &mut Ctx, title: &str, missing: &[u64], quality: &str) {
    let msg = missing
        .iter()
        .map(u64::to_string)
        .collect::<Vec<_>>()
        .join(" ");
    ui::info(&format!("Retrying missing episodes via hianime: {msg}"));
    let list = anime::anidb_search(ctx, title).unwrap_or_default();
    let exact = list
        .iter()
        .find(|a| a.title.to_lowercase() == title.to_lowercase())
        .cloned();
    let mat = exact.or_else(|| {
        list.iter()
            .find(|a| a.title.to_lowercase().contains(&title.to_lowercase()))
            .cloned()
    });
    let Some(a) = mat else {
        ui::warn("No matching title on hianime — missing episodes stay missing.");
        return;
    };
    let maps = anime::anidb_episodes(ctx, &a.id);
    if maps.is_empty() {
        ui::warn(&format!("No episodes found on hianime for '{title}'."));
        return;
    }
    let st = anime::AnimeState {
        id: a.id.clone(),
        title: title.to_string(),
        ep_maps: maps,
        ep_list: Vec::new(),
        cur_ep: 0,
        cur_row: 0,
        range_end: None,
    };
    for ep in missing {
        let rc = anime::anime_play_episode(ctx, &st, *ep, 1, quality, false);
        if rc >= 130 {
            std::process::exit(rc);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(title: &str) -> Item {
        Item {
            title: title.into(),
            content_type: "movie".into(),
            ..Default::default()
        }
    }

    #[test]
    fn rank_prefers_word_overlap() {
        let items = vec![item("Spider Man"), item("Superman"), item("Batman")];
        let ranked = rank_items(items, "spider man");
        assert_eq!(ranked[0].title, "Spider Man");
        assert_eq!(ranked.len(), 1, "low-confidence rows are dropped");
    }

    #[test]
    fn rank_requires_numbers() {
        let items = vec![item("Jailer"), item("Jailer 2"), item("Other 2")];
        let ranked = rank_items(items, "Jailer 2");
        assert_eq!(ranked.len(), 1);
        assert_eq!(ranked[0].title, "Jailer 2");
    }

    #[test]
    fn rank_keeps_a_numeric_only_title() {
        let items = vec![item("1917"), item("2012")];
        let ranked = rank_items(items, "1917");
        assert_eq!(ranked.len(), 1);
        assert_eq!(ranked[0].title, "1917");
    }

    #[test]
    fn rank_nonsense_is_empty() {
        let items = vec![item("Spider Man"), item("Batman")];
        assert!(rank_items(items, "zzzzqqq").is_empty());
    }

    #[test]
    fn episode_loop_reports_a_failed_resolution() {
        let dir = crate::test_support::temp_dir("loop");
        let curl = crate::test_support::stub(&dir, "curl", "#!/bin/sh\nexit 22\n");
        let mut ctx = crate::test_support::ctx(&curl.display().to_string());
        let ep = Episode {
            num: 1,
            url: "hapi:g:1".into(),
            quality: "720p".into(),
            size: String::new(),
        };
        let rc = episode_loop(&mut ctx, &item("Test"), vec![ep], 1, 1, None, "");
        assert_eq!(rc, 1);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
