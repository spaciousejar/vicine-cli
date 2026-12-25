// Pure text helpers for provider payloads (titles, link rows, episode rows).

use regex::Regex;
use std::process::{Command, Stdio};
use std::sync::OnceLock;

fn re(pattern: &str) -> Regex {
    Regex::new(pattern).expect("static regex")
}

fn link_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| re(r", *Link[0-9] *"))
}

/// jq's `@uri`: percent-encode everything except RFC 3986 unreserved chars.
pub fn henc(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// The four HTML entities the script decodes.
pub fn entity_decode(s: &str) -> String {
    let s = re(r"&#0*39;").replace_all(s, "'");
    s.replace("&#x27;", "'")
        .replace("&quot;", "\"")
        .replace("&amp;", "&")
}

/// Decode the handful of HTML entities the script handles, then drop terminal
/// control bytes except tab and newline.
pub fn hdec(s: &str) -> String {
    let s = entity_decode(s);
    s.chars()
        .filter(|&c| !matches!(c as u32, 0..=8 | 11..=31 | 127))
        .collect()
}

/// Filename-safe form of a title. Keeps non-Latin script and "." (the caller
/// owns path layout), strips only filesystem-hostile characters, and falls
/// back to a stable `vicine_<cksum>` name.
pub fn sanitize(s: &str) -> String {
    let t: String = s
        .chars()
        .filter(|c| !matches!(c, '/' | '\\' | '*' | '?' | '"' | '<' | '>' | '|'))
        .collect::<String>()
        .replace(' ', "_");
    if !t.is_empty() {
        return t;
    }
    format!("vicine_{}", cksum(s))
}

fn cksum(s: &str) -> String {
    let child = Command::new("cksum")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn();
    let Ok(mut child) = child else {
        return "0".into();
    };
    if let Some(mut stdin) = child.stdin.take() {
        use std::io::Write;
        let _ = stdin.write_all(s.as_bytes());
    }
    match child.wait_with_output() {
        Ok(out) => String::from_utf8_lossy(&out.stdout)
            .split_whitespace()
            .next()
            .unwrap_or("0")
            .to_string(),
        Err(_) => "0".into(),
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Link {
    pub url: String,
    pub desc: String,
    pub size: String,
}

/// "URL, Link2, ..., Description, Size" rows -> url/desc/size.
pub fn parse_links(text: &str) -> Vec<Link> {
    let mut out = Vec::new();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        let line = link_re().replace_all(line, "").into_owned();
        let url = line.split(',').next().unwrap_or("").trim().to_string();
        let rest_all = line.split_once(',').map(|x| x.1).unwrap_or("");
        let rest = rest_all.trim_start();
        if rest.is_empty() {
            continue;
        }
        let size = rest.rsplit(',').next().unwrap_or("").trim().to_string();
        let desc = match rest.rfind(',') {
            Some(i) => rest[..i].trim().to_string(),
            None => rest.to_string(),
        };
        out.push(Link { url, desc, size });
    }
    out
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Episode {
    pub num: u64,
    pub url: String,
    pub quality: String,
    pub size: String,
}

/// Normalize an episode number the way `sed 's/^0*\(.\)/\1/'` does: strip
/// leading zeros but always keep the final digit ("000" -> "0", "03" -> "3").
fn norm_ep_num(s: &str) -> Option<u64> {
    let digits: String = s.chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        return None;
    }
    let no_zeros = digits.trim_start_matches('0');
    if no_zeros.is_empty() {
        Some(0)
    } else {
        no_zeros.parse().ok()
    }
}

/// Season text -> episode rows, best variant per episode unless `want` is set.
pub fn parse_episodes(text: &str, want: &str) -> Vec<Episode> {
    let mut out = Vec::new();
    for raw in text.lines() {
        let line = raw.trim();
        if !line.starts_with("Episode") {
            continue;
        }
        let packed = line.contains("vcloud=empty");
        let ep_part = line
            .strip_prefix("Episode ")
            .and_then(|r| r.split(" : ").next())
            .unwrap_or("");
        let Some(num) = norm_ep_num(ep_part) else {
            continue;
        };
        let variants_part = match line.find(" : ") {
            Some(i) => &line[i + 3..],
            None => "",
        };
        let variants: Vec<&str> = variants_part.split(" : ").collect();
        let mut best = variants.last().copied().unwrap_or("");
        if !want.is_empty() {
            let matched = variants
                .iter()
                .rev()
                .find(|v| {
                    let q = v.rsplit(',').next().unwrap_or("").trim();
                    q.eq_ignore_ascii_case(want)
                })
                .copied();
            if let Some(m) = matched {
                best = m;
            }
        }
        let url = best.split(',').next().unwrap_or("").trim().to_string();
        let (url, quality, size) = if packed {
            let after = best.split_once("vcloud=").map(|(_, r)| r).unwrap_or("");
            let tok = after
                .split(',')
                .map(str::trim)
                .find(|f| f.starts_with("http://") || f.starts_with("https://"));
            let Some(tok) = tok else { continue };
            let base = url.split('?').next().unwrap_or("");
            let qual = best.rsplit(',').next().unwrap_or("").trim().to_string();
            (format!("{base}?vcloud={tok}"), qual, String::new())
        } else {
            let rest = best.split_once(',').map(|x| x.1).unwrap_or("");
            let qual = rest.rsplit(',').next().unwrap_or("").trim().to_string();
            let size = match rest.rfind(',') {
                Some(i) => rest[..i].trim().to_string(),
                None => String::new(),
            };
            (url, qual, size)
        };
        out.push(Episode {
            num,
            url,
            quality,
            size,
        });
    }
    out
}

/// All quality variants for one episode number, preferred first.
pub fn episode_variants(text: &str, ep_num: u64, want: &str) -> Vec<Episode> {
    let want = want.trim().to_lowercase();
    for raw in text.lines() {
        let line = raw.trim();
        if !line.starts_with("Episode ") {
            continue;
        }
        let packed = line.contains("vcloud=empty");
        let ep_part = line
            .strip_prefix("Episode ")
            .and_then(|r| r.split(" : ").next())
            .unwrap_or("");
        let Some(num) = norm_ep_num(ep_part) else {
            continue;
        };
        if num != ep_num {
            continue;
        }
        let variants_part = match line.find(" : ") {
            Some(i) => &line[i + 3..],
            None => "",
        };
        let mut out: Vec<Episode> = variants_part
            .split(" : ")
            .filter_map(|best| {
                let url = best.split(',').next().unwrap_or("").trim().to_string();
                if url.is_empty() {
                    return None;
                }
                let (url, quality, size) = if packed {
                    let after = best.split_once("vcloud=").map(|(_, r)| r).unwrap_or("");
                    let tok = after
                        .split(',')
                        .map(str::trim)
                        .find(|f| f.starts_with("http://") || f.starts_with("https://"))?;
                    let base = url.split('?').next().unwrap_or("");
                    let qual = best.rsplit(',').next().unwrap_or("").trim().to_string();
                    (format!("{base}?vcloud={tok}"), qual, String::new())
                } else {
                    let rest = best.split_once(',').map(|x| x.1).unwrap_or("");
                    let qual = rest.rsplit(',').next().unwrap_or("").trim().to_string();
                    let size = match rest.rfind(',') {
                        Some(i) => rest[..i].trim().to_string(),
                        None => String::new(),
                    };
                    (url, qual, size)
                };
                Some(Episode {
                    num,
                    url,
                    quality,
                    size,
                })
            })
            .collect();
        // preferred quality first, then higher resolution first
        out.sort_by(|a, b| {
            let am = if !want.is_empty() && a.quality.to_lowercase() == want {
                0
            } else {
                1
            };
            let bm = if !want.is_empty() && b.quality.to_lowercase() == want {
                0
            } else {
                1
            };
            let ar = super_resolution_of(&a.quality);
            let br = super_resolution_of(&b.quality);
            am.cmp(&bm).then(br.cmp(&ar))
        });
        return out;
    }
    Vec::new()
}

fn super_resolution_of(q: &str) -> i64 {
    let digits: String = q.chars().filter(|c| c.is_ascii_digit()).collect();
    digits.parse().unwrap_or(0)
}

/// Distinct qualities a season text actually offers, sorted.
pub fn qualities_of(season_text: &str) -> Vec<String> {
    let mut set = std::collections::BTreeSet::new();
    let qre = re(r"[0-9]+p");
    for line in season_text.lines() {
        let Some(rest) = line.strip_prefix("Episode ") else {
            continue;
        };
        let Some((_n, variants)) = rest.split_once(" : ") else {
            continue;
        };
        for v in variants.split(" : ") {
            let q = v.rsplit(',').next().unwrap_or("").trim();
            if let Some(m) = qre.find(q) {
                set.insert(m.as_str().to_string());
            }
        }
    }
    set.into_iter().collect()
}

/// Leading start / trailing end of an `-e` range, keeping the "-1" forms.
pub fn range_bounds(req: &str) -> (String, String) {
    let start = if req.starts_with("-1") {
        "-1".to_string()
    } else {
        req.chars().take_while(|c| c.is_ascii_digit()).collect()
    };
    let end = if req.ends_with("-1") {
        "-1".to_string()
    } else {
        req.chars()
            .rev()
            .take_while(|c| c.is_ascii_digit())
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .collect()
    };
    (start, end)
}

fn numeric(s: &str) -> Option<f64> {
    let t = s.trim();
    if t.is_empty() {
        return None;
    }
    t.parse::<f64>().ok()
}

/// Narrow rows by an `-e` request (N, N-M, -1), comparing the first field.
/// Generic over the row type so series episodes and anime episode numbers
/// share one implementation.
pub fn eps_by_request<T: Clone>(lines: &[T], first: impl Fn(&T) -> String, req: &str) -> Vec<T> {
    if req.is_empty() {
        return lines.to_vec();
    }
    if req == "-1" {
        let Some(last) = lines.last() else {
            return vec![];
        };
        let l = first(last);
        return lines.iter().filter(|x| first(x) == l).cloned().collect();
    }
    if let Some(dash) = req.find('-') {
        let mut start = req[..dash].to_string();
        let mut end = req[dash + 1..].to_string();
        if end == "-1" {
            end = match lines.last() {
                Some(l) => first(l),
                None => return vec![],
            };
        }
        if start.is_empty() {
            start = "0".into();
        }
        return lines
            .iter()
            .filter(|x| {
                let id = first(x);
                match (numeric(&id), numeric(&start), numeric(&end)) {
                    (Some(a), Some(s), Some(e)) => a >= s && a <= e,
                    _ => id >= start && id <= end,
                }
            })
            .cloned()
            .collect();
    }
    lines.iter().filter(|x| first(x) == req).cloned().collect()
}

/// m3u8 master playlist -> "RESp>URL" lines, best first.
pub fn anime_variants(master: &str, master_dir: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut res = String::new();
    let res_re = re(r"RESOLUTION=[0-9]+x([0-9]+)");
    let prefix_re = re(r"^([0-9]+)/");
    let path_re = re(r"/([0-9]+)/index\.m3u8$");
    for line in master.lines() {
        if line.contains("RESOLUTION=") {
            res = res_re
                .captures(line)
                .map(|c| c[1].to_string())
                .unwrap_or_default();
        }
        let is_variant = (line.starts_with(|c: char| c.is_ascii_digit())
            && line.ends_with("/index.m3u8"))
            || (line.starts_with("http") && line.ends_with("index.m3u8"));
        if !is_variant {
            continue;
        }
        if res.is_empty() {
            res = prefix_re
                .captures(line)
                .map(|c| c[1].to_string())
                .unwrap_or_default();
        }
        if res.is_empty() {
            res = path_re
                .captures(line)
                .map(|c| c[1].to_string())
                .unwrap_or_default();
        }
        let url = if line.starts_with("http") {
            line.to_string()
        } else {
            format!("{master_dir}/{line}")
        };
        out.push(format!("{res}p>{url}"));
        res.clear();
    }
    // sort -rn on the whole line: numeric resolution descending, ties in
    // byte order (GNU sort's last-resort comparison).
    out.sort_by(|a, b| {
        let ra = res_of(a);
        let rb = res_of(b);
        rb.cmp(&ra).then_with(|| a.cmp(b))
    });
    out
}

pub fn res_of(line: &str) -> u64 {
    line.split('p').next().unwrap_or("").parse().unwrap_or(0)
}

/// Pick one "RESp>URL" line: best, worst, or the first matching quality.
pub fn anime_pick_quality(links: &[String], quality: &str) -> Option<String> {
    let lines: Vec<&String> = links.iter().filter(|l| !l.is_empty()).collect();
    let picked = match quality {
        "best" => lines.first().map(|s| s.to_string()),
        "worst" => lines
            .iter()
            .rev()
            .find(|l| {
                let digits = l.chars().take_while(|c| c.is_ascii_digit()).count();
                (3..=4).contains(&digits)
            })
            .map(|s| s.to_string()),
        q => lines.iter().find(|l| l.contains(q)).map(|s| s.to_string()),
    };
    picked.or_else(|| lines.first().map(|s| s.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn henc_matches_jq_uri() {
        assert_eq!(henc("a b&c#d/e"), "a%20b%26c%23d%2Fe");
        assert_eq!(henc("A-z_0.9~"), "A-z_0.9~");
        assert_eq!(
            henc("हिन्दी"),
            "%E0%A4%B9%E0%A4%BF%E0%A4%A8%E0%A5%8D%E0%A4%A6%E0%A5%80"
        );
    }

    #[test]
    fn hdec_entities_and_controls() {
        assert_eq!(hdec("a&#039;b&#x27;c&quot;d&amp;e"), "a'b'c\"d&e");
        assert_eq!(hdec("x\u{1b}[31my\u{7}z\tkeep\tnl"), "x[31myz\tkeep\tnl");
    }

    #[test]
    fn sanitize_keeps_script_and_dots() {
        assert_eq!(sanitize("a/b"), "ab");
        assert_eq!(sanitize(".."), "..");
        assert_eq!(sanitize("a b"), "a_b");
        assert_eq!(sanitize("x*y?z\"q<r>s|t"), "xyzqrst");
        assert_eq!(sanitize("हिन्दी दुबई"), "हिन्दी_दुबई");
        assert_eq!(sanitize("."), ".");
        assert!(sanitize("///").starts_with("vicine_"));
    }

    #[test]
    fn links_parse() {
        let text = "https://a/1.mp4, Link2, Link3, 1080p, 1.2 GB\n\nhttps://b/2.mp4, 720p, 400 MB";
        let links = parse_links(text);
        assert_eq!(links.len(), 2);
        assert_eq!(links[0].url, "https://a/1.mp4");
        assert_eq!(links[0].desc, "1080p");
        assert_eq!(links[0].size, "1.2 GB");
        assert_eq!(links[1].desc, "720p");
        assert_eq!(links[1].size, "400 MB");
    }

    #[test]
    fn episodes_parse_best_and_quality() {
        let text = "Episode 03 : https://x/3-480.mp4,100 MB,480p : https://x/3-1080.mp4,1 GB,1080p\nEpisode 4 : https://x/4-720.mp4,500 MB,720p";
        let best = parse_episodes(text, "best");
        assert_eq!(best.len(), 2);
        assert_eq!(best[0].num, 3);
        assert_eq!(best[0].url, "https://x/3-1080.mp4");
        assert_eq!(best[0].quality, "1080p");
        let q = parse_episodes(text, "720p");
        assert_eq!(
            q[0].url, "https://x/3-1080.mp4",
            "no 720 variant for ep 3 keeps best"
        );
        assert_eq!(q[1].url, "https://x/4-720.mp4");
    }

    #[test]
    fn episodes_packed_tuple() {
        let text = "Episode 1 : https://worker/x?vcloud=empty,empty,https://host/ID,empty,720p";
        let eps = parse_episodes(text, "best");
        assert_eq!(eps.len(), 1);
        assert_eq!(eps[0].url, "https://worker/x?vcloud=https://host/ID");
        assert_eq!(eps[0].quality, "720p");
        assert_eq!(eps[0].size, "");
    }

    #[test]
    fn qualities_sorted_unique() {
        let text = "Episode 1 : u,1 GB,1080p : u2,2 GB,720p\nEpisode 2 : u3,3 GB,1080p";
        assert_eq!(qualities_of(text), vec!["1080p", "720p"]);
    }

    #[test]
    fn eps_request_matrix() {
        let lines: Vec<String> = ["1", "2", "3", "4", "5"]
            .iter()
            .map(|n| format!("{n}\turl"))
            .collect();
        let first = |l: &String| l.split('\t').next().unwrap_or("").to_string();
        let nums = |v: Vec<String>| {
            v.iter()
                .map(|l| l.split('\t').next().unwrap().to_string())
                .collect::<Vec<_>>()
        };
        assert_eq!(
            nums(eps_by_request(&lines, first, "")),
            ["1", "2", "3", "4", "5"]
        );
        assert_eq!(nums(eps_by_request(&lines, first, "3")), ["3"]);
        assert_eq!(nums(eps_by_request(&lines, first, "2-4")), ["2", "3", "4"]);
        assert_eq!(nums(eps_by_request(&lines, first, "4--1")), ["4", "5"]);
        assert_eq!(nums(eps_by_request(&lines, first, "-1")), ["5"]);
        assert!(eps_by_request(&lines, first, "99").is_empty());
    }

    #[test]
    fn variants_parse_and_sort() {
        let master = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1280x720\n720/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2000\n1080/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=500,RESOLUTION=1920x1080\n1080/index.m3u8";
        let out = anime_variants(master, "dir");
        assert_eq!(out.iter().filter(|l| l.starts_with("1080p>")).count(), 2);
        assert_eq!(out.iter().filter(|l| l.starts_with("720p>")).count(), 1);
        assert!(out[0].starts_with("1080p>"));
        let abs = "#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1280x720\nhttps://cdn.example/video/720/index.m3u8";
        assert_eq!(
            anime_variants(abs, "dir")[0],
            "720p>https://cdn.example/video/720/index.m3u8"
        );
        let iframe = "#EXT-X-STREAM-INF:BANDWIDTH=500,RESOLUTION=1280x720\n720/index.m3u8\n#EXT-X-I-FRAME-STREAM-INF:RESOLUTION=1920x1080,URI=1080/index.m3u8";
        assert!(!anime_variants(iframe, "dir")
            .iter()
            .any(|l| l.contains("I-FRAME")));
    }

    #[test]
    fn pick_quality_modes() {
        let links: Vec<String> = ["1080p>a", "720p>b", "480p>c"]
            .iter()
            .map(|s| s.to_string())
            .collect();
        assert_eq!(anime_pick_quality(&links, "best").unwrap(), "1080p>a");
        assert_eq!(anime_pick_quality(&links, "worst").unwrap(), "480p>c");
        assert_eq!(anime_pick_quality(&links, "720p").unwrap(), "720p>b");
        assert_eq!(anime_pick_quality(&links, "2160p").unwrap(), "1080p>a");
    }
}
