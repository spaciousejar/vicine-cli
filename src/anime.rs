// The anime provider (hianime.at): HTML search, episode maps, the ZokoAnime
// embed decoder and the anime play/download loops.

use crate::config::{Ctx, ANIME_BASE, ANIME_EMBED_REF, VICINE_UA};
use crate::download::do_download;
use crate::history;
use crate::http::{is_http_url, read_line};
use crate::player::play_url;
use crate::text::{
    anime_pick_quality, anime_variants, entity_decode, eps_by_request, hdec, henc, range_bounds,
    sanitize,
};
use crate::ui;
use base64::Engine;
use regex::Regex;
use serde_json::Value;
use std::io::IsTerminal;

const ZOKO_KEY: &[u8] = b"otaku-embed-v1";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AnimeRef {
    pub id: String,
    pub title: String,
}

pub struct AnimeState {
    pub id: String,
    pub title: String,
    /// (internal id, episode number) in provider order; repeats survive.
    pub ep_maps: Vec<(String, String)>,
    pub ep_list: Vec<u64>,
    pub cur_ep: u64,
    pub cur_row: usize, // 1-based row in ep_list
    pub range_end: Option<String>,
}

impl AnimeState {
    fn new(id: String, title: String, ep_maps: Vec<(String, String)>) -> AnimeState {
        let ep_list: Vec<u64> = ep_maps.iter().filter_map(|(_, n)| n.parse().ok()).collect();
        AnimeState {
            id,
            title,
            ep_maps,
            ep_list,
            cur_ep: 0,
            cur_row: 0,
            range_end: None,
        }
    }
}

fn anidb_get(ctx: &Ctx, url: &str, max_time: u32) -> Result<String, ()> {
    if !is_http_url(url) {
        return Err(());
    }
    ctx.http.get_raw(url, Some(VICINE_UA), None, max_time)
}

fn cdn_get(ctx: &Ctx, url: &str) -> Result<String, ()> {
    if !is_http_url(url) {
        return Err(());
    }
    ctx.http
        .get_raw(url, Some(VICINE_UA), Some(ANIME_EMBED_REF), 15)
}

/// Search hianime; page 2 is tried when page 1 parses empty.
pub fn anidb_search(ctx: &Ctx, query: &str) -> Option<Vec<AnimeRef>> {
    let q = henc(query);
    let anchor =
        Regex::new(r#"<a href="([^"]*/watch/[^"]+)"[^>]*title="([^"]*)"[^>]*data-id="([0-9]+)""#)
            .unwrap();
    let mut rows: Vec<AnimeRef> = Vec::new();
    let mut last_page = String::new();
    for page in 1..=2 {
        let url = format!("{ANIME_BASE}/search?keyword={q}&page={page}");
        let (body, code) = ctx.http.get_raw_status(&url, VICINE_UA, 10);
        if code == 403 || code == 429 {
            ui::die(&format!(
                "hianime is rate-limiting this IP (HTTP {code}) — wait a bit and retry."
            ));
        }
        last_page = body;
        let joined = last_page.replace('\n', " ");
        rows = anchor
            .captures_iter(&joined)
            .map(|c| AnimeRef {
                id: c[3].to_string(),
                title: entity_decode(&c[2]),
            })
            .collect();
        if !rows.is_empty() {
            break;
        }
    }
    if rows.is_empty() {
        let low = last_page.to_lowercase();
        if low.contains("challenge") || low.contains("captcha") {
            ui::die("hianime is bot-challenging us — wait a bit and retry.");
        }
        return None;
    }
    Some(rows)
}

/// Episode map: (internal id, episode number), deduplicated whole rows.
pub fn anidb_episodes(ctx: &Ctx, anime_id: &str) -> Vec<(String, String)> {
    let tail = anime_id.rsplit('-').next().unwrap_or(anime_id);
    let url = format!("{ANIME_BASE}/api/theme/episode/list/{tail}");
    let Ok(body) = anidb_get(ctx, &url, 30) else {
        return Vec::new();
    };
    let Ok(v) = serde_json::from_str::<Value>(&body) else {
        return Vec::new();
    };
    let html = v.get("html").and_then(Value::as_str).unwrap_or("");
    let re = Regex::new(r#"data-number="([0-9]+)"\s*data-id="([0-9]+)""#).unwrap();
    let mut seen = std::collections::HashSet::new();
    let mut out = Vec::new();
    for c in re.captures_iter(html) {
        let row = (c[2].to_string(), c[1].to_string());
        if seen.insert(row.clone()) {
            out.push(row);
        }
    }
    out
}

fn b64_decode(s: &str) -> Option<Vec<u8>> {
    let cleaned: String = s.chars().filter(|c| !c.is_whitespace()).collect();
    base64::engine::general_purpose::STANDARD
        .decode(&cleaned)
        .or_else(|_| base64::engine::general_purpose::STANDARD_NO_PAD.decode(&cleaned))
        .ok()
}

/// window.__P decoder: base64 -> XOR with the repeating embed key.
pub fn zoko_xor(blob: &str) -> String {
    let Some(data) = b64_decode(blob) else {
        return String::new();
    };
    let out: Vec<u8> = data
        .iter()
        .enumerate()
        .map(|(i, b)| b ^ ZOKO_KEY[i % ZOKO_KEY.len()])
        .collect();
    String::from_utf8_lossy(&out).into_owned()
}

pub fn zoko_src_of(page: &str) -> Option<String> {
    let blob_re = Regex::new(r#"window\.__P="([^"]+)""#).unwrap();
    let blob = blob_re.captures(page)?.get(1)?.as_str();
    let dec = zoko_xor(blob);
    if dec.is_empty() {
        return None;
    }
    let src_re = Regex::new(r#""src":"([^"]+)""#).unwrap();
    Some(src_re.captures(&dec)?.get(1)?.as_str().to_string())
}

/// Master playlist variants for one episode occurrence.
pub fn anidb_m3u8(ctx: &Ctx, st: &AnimeState, ep_no: u64, occ: usize) -> Option<String> {
    let want = ep_no.to_string();
    let ep_id = st
        .ep_maps
        .iter()
        .filter(|(_, n)| *n == want)
        .nth(occ.saturating_sub(1))?
        .0
        .clone();
    let lang = if ctx.anime_mode == "dub" {
        "dub"
    } else {
        "sub"
    };
    let url = format!("{ANIME_BASE}/api/theme/episode/servers?episodeId={ep_id}");
    let page = anidb_get(ctx, &url, 10).ok()?;
    let v: Value = serde_json::from_str(&page).ok()?;
    let html = v.get("html").and_then(Value::as_str).unwrap_or("");
    let joined = html.replace('\n', " ");
    let tag_re = Regex::new(&format!(
        r#"server-item[^>]*data-type="{lang}"[^>]*data-server-name="ZokoAnime"[^>]*data-hash="([^"]+)""#
    ))
    .unwrap();
    // The sed pattern this replaces was greedy, so keep the LAST matching tag.
    let hash = tag_re
        .captures_iter(&joined)
        .last()?
        .get(1)?
        .as_str()
        .to_string();
    let embed = String::from_utf8_lossy(&b64_decode(&hash)?).into_owned();
    let embed_page = cdn_get(ctx, &embed).ok()?;
    let master = zoko_src_of(&embed_page)?;
    let mp = cdn_get(ctx, &master).unwrap_or_default();
    let master_dir = match master.rfind('/') {
        Some(i) if i > 0 => master[..i].to_string(),
        _ => ".".to_string(),
    };
    let listed = anime_variants(&mp, &master_dir);
    if listed.is_empty() {
        return Some(format!("auto>{master}"));
    }
    Some(listed.join("\n"))
}

pub fn anime_play_episode(
    ctx: &Ctx,
    st: &AnimeState,
    ep_no: u64,
    occ: usize,
    quality: &str,
    quiet: bool,
) -> i32 {
    let Some(links) = anidb_m3u8(ctx, st, ep_no, occ) else {
        ui::warn(&format!("No sources found for ep {ep_no}"));
        return 1;
    };
    let lines: Vec<String> = links.lines().map(str::to_string).collect();
    let Some(chosen) = anime_pick_quality(&lines, quality) else {
        ui::warn(&format!("No sources found for ep {ep_no}"));
        return 1;
    };
    let video = chosen
        .split_once('>')
        .map(|(_, u)| u.to_string())
        .unwrap_or_default();
    if video.is_empty() {
        ui::warn(&format!("No valid stream for ep {ep_no}."));
        return 1;
    }
    if ctx.download_all_mode {
        let safe = sanitize(&st.title);
        let epnum = format!("{ep_no:02}");
        do_download(
            ctx,
            &video,
            &format!("{safe}/season-{occ}/S{occ}E{epnum}"),
            Some(ANIME_EMBED_REF),
            quiet,
        )
    } else {
        ui::info(&format!("Playing ep {ep_no}: {}", st.title));
        let out = play_url(
            ctx,
            &video,
            &format!("{} - Episode {ep_no}", st.title),
            Some(ANIME_EMBED_REF),
        );
        let rc = out.rc;
        if let Some(c) = out.child {
            crate::proc::reap(c);
        }
        if rc == 0 {
            history::update_history(
                &ctx.histfile,
                &st.id,
                &st.title,
                "anime",
                "0",
                &ep_no.to_string(),
            );
        }
        if ctx.exit_after() {
            std::process::exit(rc);
        }
        rc
    }
}

/// Play loop: tracks the list row so split-cour repeats stay distinct.
/// Returns the exit code of the last episode played.
pub fn anime_play_loop(ctx: &mut Ctx, st: &mut AnimeState) -> i32 {
    let mut last_rc = 1;
    let mut failed = 0i32;
    loop {
        if !st.ep_list.contains(&st.cur_ep) {
            ui::warn(&format!("Episode {} not available.", st.cur_ep));
            break;
        }
        let total = st.ep_list.len();
        if st.cur_row == 0 || st.cur_row > total || st.ep_list[st.cur_row - 1] != st.cur_ep {
            st.cur_row = st
                .ep_list
                .iter()
                .position(|e| *e == st.cur_ep)
                .map(|i| i + 1)
                .unwrap_or(0);
        }
        let occ = st
            .ep_list
            .iter()
            .take(st.cur_row)
            .filter(|e| **e == st.cur_ep)
            .count()
            .max(1);
        let quality = ctx.quality.clone();
        let rc = anime_play_episode(ctx, st, st.cur_ep, occ, &quality, false);
        last_rc = rc;
        if rc >= 130 {
            std::process::exit(rc);
        }
        if rc != 0 {
            failed = 1;
        }

        if let Some(end) = st.range_end.clone() {
            if (end != "last" && st.cur_ep.to_string() == end) || st.cur_row >= total {
                st.range_end = None;
            } else {
                st.cur_row += 1;
                st.cur_ep = st.ep_list[st.cur_row - 1];
                continue;
            }
        }
        // -d is a one-shot download (or a range), like the hicine series path.
        if ctx.player_function == "download" {
            return if failed != 0 { 1 } else { last_rc };
        }

        let mut opts = vec!["replay".to_string()];
        if st.cur_row > 1 {
            opts.push("previous".into());
        }
        if st.cur_row < total {
            opts.push("next".into());
        }
        opts.extend(["select", "change_quality", "quit"].map(str::to_string));
        let Some(ctrl) = ui::menu(
            &ctx.menu,
            &format!("Playing ep {}: {}... ", st.cur_ep, st.title),
            &[],
            &opts.join("\n"),
        ) else {
            break;
        };
        match ctrl.as_str() {
            "next" => {
                if st.cur_row < total {
                    st.cur_row += 1;
                }
                st.cur_ep = st.ep_list[st.cur_row - 1];
            }
            "previous" => {
                if st.cur_row > 1 {
                    st.cur_row -= 1;
                }
                st.cur_ep = st.ep_list[st.cur_row - 1];
            }
            "replay" => {}
            "select" => {
                let list: Vec<String> = st.ep_list.iter().map(|e| e.to_string()).collect();
                if let Some(pick) =
                    ui::numbered_menu(&ctx.menu, "Select episode: ", &list.join("\n"))
                {
                    if let Ok(row) = pick
                        .split_whitespace()
                        .next()
                        .unwrap_or("")
                        .parse::<usize>()
                    {
                        if row >= 1 && row <= total {
                            st.cur_row = row;
                        }
                    }
                }
                st.cur_ep = st.ep_list[st.cur_row - 1];
            }
            "change_quality" => {
                if let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality: ", "") {
                    ctx.quality = q;
                }
            }
            _ => break,
        }
    }
    last_rc
}

/// Resume an anime from history.
pub fn anime_resume(ctx: &mut Ctx, anime_id: &str, title: &str, ep_db: &str) -> i32 {
    ui::info(&format!("Fetching episodes for {title}"));
    let ep_maps = anidb_episodes(ctx, anime_id);
    if ep_maps.is_empty() {
        ui::warn("No episodes found — this history entry was written by an older provider. Clear it with 'vicine -C'.");
        return 1;
    }
    let mut st = AnimeState::new(anime_id.to_string(), title.to_string(), ep_maps);
    if st.ep_list.is_empty() {
        ui::die(&format!("No episodes found for {title}."));
    }
    st.cur_ep = ep_db.parse().unwrap_or(0);
    if !st.ep_list.contains(&st.cur_ep) {
        ui::warn(&format!(
            "Episode {ep_db} not available; starting from latest."
        ));
        st.cur_ep = *st.ep_list.last().unwrap();
    }
    st.range_end = None;
    st.cur_row = 0;
    anime_play_loop(ctx, &mut st)
}

/// Main anime flow: search -> select -> episode select -> play loop.
pub fn cmd_anime(ctx: &mut Ctx, query: &str) -> i32 {
    if query.is_empty() {
        ui::die("Missing anime search query");
    }
    let Some(list) = anidb_search(ctx, query) else {
        if ctx.in_chain {
            return 1;
        }
        ui::die("No confident match found.");
    };

    let chosen: Option<AnimeRef> = if let Some(nth) = ctx.select_nth.clone() {
        let Ok(n) = nth.parse::<usize>() else {
            ui::die(&format!("Selection must be a non-negative integer: {nth}"));
        };
        if n >= list.len() {
            ui::die(&format!(
                "Selection {n} out of range (0-{})",
                list.len() - 1
            ));
        }
        Some(list[n].clone())
    } else {
        let lines: Vec<String> = list
            .iter()
            .map(|a| format!("{}\t{}", a.id, a.title))
            .collect();
        let pick = ui::numbered_menu(&ctx.menu, "Select anime: ", &lines.join("\n"));
        let Some(pick) = pick else { return 0 };
        if pick.trim().is_empty() {
            return 0;
        }
        let row: usize = pick
            .split_whitespace()
            .next()
            .unwrap_or("")
            .parse()
            .unwrap_or(0);
        if row >= 1 && row <= list.len() {
            Some(list[row - 1].clone())
        } else {
            None
        }
    };
    let Some(anime) = chosen else {
        ui::die("Invalid anime selection");
    };

    ui::info(&format!("Fetching episodes for {}", anime.title));
    let ep_maps = anidb_episodes(ctx, &anime.id);
    if ep_maps.is_empty() {
        ui::die("No episodes found.");
    }
    let mut st = AnimeState::new(anime.id.clone(), hdec(&anime.title), ep_maps);

    if ctx.info_only && !ctx.download_all_mode {
        println!("  {}\n  {} episodes", st.title, st.ep_list.len());
        return 0;
    }

    if ctx.download_all_mode {
        return download_all_anime(ctx, &mut st);
    }

    // Episode selection: -e flag / range / -1 / interactive.
    match ctx.requested_eps.clone() {
        req if req.is_empty() => {
            if let Some(re) = ctx.resume_ep.clone() {
                st.cur_ep = re.parse().unwrap_or(0);
            } else {
                let list: Vec<String> = st.ep_list.iter().map(|e| e.to_string()).collect();
                let Some(pick) = ui::picker(
                    &ctx.menu,
                    ctx.select_nth.as_deref(),
                    "Select episode: ",
                    &[],
                    &ui::numbered(&list.join("\n")),
                ) else {
                    return 0;
                };
                if pick.trim().is_empty() {
                    return 0;
                }
                let row: usize = pick
                    .split_whitespace()
                    .next()
                    .unwrap_or("")
                    .parse()
                    .unwrap_or(0);
                if row >= 1 && row <= st.ep_list.len() {
                    st.cur_ep = st.ep_list[row - 1];
                }
                st.cur_row = row;
            }
        }
        req if req == "-1" => {
            st.cur_ep = *st.ep_list.last().unwrap_or(&0);
        }
        req if req.contains('-') => {
            let (start_s, end_s) = range_bounds(&req);
            let start: u64 = start_s.parse().unwrap_or_else(|_| {
                ui::die(&format!("Episode {start_s} not found."));
            });
            if !st.ep_list.contains(&start) {
                ui::die(&format!("Episode {start} not found."));
            }
            st.cur_ep = start;
            if end_s == "-1" {
                st.range_end = Some("last".into());
            } else {
                let end: u64 = end_s.parse().unwrap_or_else(|_| {
                    ui::die(&format!("Episode {end_s} not found."));
                });
                if !st.ep_list.contains(&end) {
                    ui::die(&format!("Episode {end} not found."));
                }
                if start > end {
                    ui::die(&format!("Invalid episode range: {start}-{end}"));
                }
                st.range_end = Some(end.to_string());
            }
        }
        req => {
            let n: u64 = req.parse().unwrap_or_else(|_| {
                ui::die(&format!("Episode {req} not found."));
            });
            if !st.ep_list.contains(&n) {
                ui::die(&format!("Episode {req} not found."));
            }
            st.cur_ep = n;
        }
    }

    anime_play_loop(ctx, &mut st)
}

fn download_all_anime(ctx: &mut Ctx, st: &mut AnimeState) -> i32 {
    let narrowed: Vec<u64> = eps_by_request(&st.ep_list, |n| n.to_string(), &ctx.requested_eps);
    let mut rstart: Option<u64> = None;
    let mut rend: Option<u64> = None;

    if std::io::stdin().is_terminal() {
        // Representative qualities from the first episode's master playlist.
        let mut ql = String::new();
        if let Some(first) = narrowed.first() {
            if let Some(links) = anidb_m3u8(ctx, st, *first, 1) {
                let mut qs: Vec<String> = links
                    .lines()
                    .filter_map(|l| l.split_once('p').map(|(n, _)| format!("{n}p")))
                    .filter(|q| q[..q.len() - 1].chars().all(|c| c.is_ascii_digit()))
                    .collect();
                qs.sort_by_key(|q| q.trim_end_matches('p').parse::<u64>().unwrap_or(0));
                qs.dedup();
                ql = qs.join("\n");
            }
        }
        let Some(q) = ui::pick_quality_menu(&ctx.menu, "Quality to download: ", &ql) else {
            return 0;
        };
        ctx.quality = q;
        print!("\n  Episode range to download (e.g. 1-50, empty = all): ");
        let _ = std::io::Write::flush(&mut std::io::stdout());
        let range = read_line();
        if !range.is_empty() {
            let start_s: String = range.chars().take_while(|c| c.is_ascii_digit()).collect();
            let end_s: String = range
                .chars()
                .rev()
                .take_while(|c| c.is_ascii_digit())
                .collect::<Vec<_>>()
                .into_iter()
                .rev()
                .collect();
            if start_s.is_empty() || end_s.is_empty() {
                ui::die(&format!("Invalid episode range: {range}"));
            }
            rstart = start_s.parse().ok();
            rend = end_s.parse().ok();
            if let (Some(s), Some(e)) = (rstart, rend) {
                if s > e {
                    ui::die(&format!("Invalid episode range: {s}-{e}"));
                }
            }
        }
    }

    let in_range = |ep: u64| -> bool {
        match (rstart, rend) {
            (Some(s), Some(e)) => ep >= s && ep <= e,
            _ => true,
        }
    };
    let total = narrowed.iter().filter(|e| in_range(**e)).count();

    if std::io::stdin().is_terminal() {
        let label = if total == 1 { "episode" } else { "episodes" };
        print!(
            "\n  {}Download {total} {label} of '{}'?{} [Y/n] ",
            ui::col(ui::C_YELLOW),
            st.title,
            ui::col(ui::C_RESET)
        );
        let _ = std::io::Write::flush(&mut std::io::stdout());
        let yn = read_line();
        if !(yn.is_empty() || yn == "y" || yn == "Y") {
            std::process::exit(0);
        }
    }

    // Tag every row with which occurrence of its number it is.
    let mut occ: std::collections::HashMap<u64, usize> = std::collections::HashMap::new();
    let rows: Vec<(u64, usize)> = narrowed
        .iter()
        .map(|ep| {
            let n = occ.entry(*ep).or_insert(0);
            *n += 1;
            (*ep, *n)
        })
        .filter(|(ep, _)| in_range(*ep))
        .collect();

    let mut done = 0usize;
    let mut failed = 0usize;
    let mut successes: Vec<u64> = Vec::new();
    let dl_jobs = ctx.dl_jobs;
    let quality = ctx.quality.clone();

    if dl_jobs > 1 {
        let ctx_ref: &Ctx = ctx;
        let st_ref: &AnimeState = st;
        successes = crate::proc::run_batch(
            &rows,
            dl_jobs,
            total,
            &mut done,
            &mut failed,
            |&(ep, occ)| {
                (
                    Some(ep),
                    anime_play_episode(ctx_ref, st_ref, ep, occ, &quality, true),
                )
            },
        );
    } else {
        for (ep, occ) in &rows {
            let rc = anime_play_episode(ctx, st, *ep, *occ, &quality, false);
            if rc >= 130 {
                std::process::exit(rc);
            }
            if rc != 0 {
                failed += 1;
            } else {
                successes.push(*ep);
            }
            done += 1;
            ui::progress(done, total);
        }
    }

    if let Some(last) = successes.iter().max() {
        history::update_history(
            &ctx.histfile,
            &st.id,
            &st.title,
            "anime",
            "0",
            &last.to_string(),
        );
    }
    if failed > 0 {
        ui::warn(&format!("{failed} episode(s) failed."));
        return 1;
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zoko_decoder_matches_a_known_plaintext() {
        // base64(XOR("otaku-embed-v1", r#"{"src":"https://cdn.test/master.m3u8"}"#))
        const BLOB: &str = "FFYSGRYPX08KERBdBQtAWwIPGwMRCBERS0AXQhsRE0UYHhBVQBg=";
        let page = format!(r#"<script>window.__P="{BLOB}"</script>"#);
        assert_eq!(
            zoko_src_of(&page).as_deref(),
            Some("https://cdn.test/master.m3u8")
        );
        assert_eq!(zoko_src_of("window.__P=\"not base64!\""), None);
    }
}
