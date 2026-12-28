// The hicine provider: catalogue/search API, item enrichment and the
// group -> host -> option -> media token chain.

use crate::config::HICINE_BASE;
use crate::http::{is_http_url, Http};
use crate::text::henc;
use crate::ui;
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet, HashSet};

#[derive(Clone, Debug, Default)]
pub struct Item {
    pub title: String,
    pub content_type: String,
    pub url_slug: String,
    pub year: String,
    pub season: String,
    pub latest: String,
    pub links: String,
    pub seasons: BTreeMap<u32, String>,
    pub season_zip: String,
    pub raw: Value,
}

fn val_str(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

impl Item {
    pub fn from_map(v: &Value) -> Item {
        let kind = v.get("kind").and_then(Value::as_str).unwrap_or("");
        Item {
            title: val_str(v.get("title").unwrap_or(&Value::Null)),
            content_type: if kind == "series" {
                "series".into()
            } else {
                "movie".into()
            },
            url_slug: val_str(
                v.get("url_slug")
                    .or_else(|| v.get("id"))
                    .unwrap_or(&Value::Null),
            ),
            year: val_str(v.get("year").unwrap_or(&Value::Null)),
            season: val_str(v.get("season").unwrap_or(&Value::Null)),
            latest: val_str(v.get("latest").unwrap_or(&Value::Null)),
            raw: v.clone(),
            ..Default::default()
        }
    }

    pub fn from_title_payload(v: &Value, slug: &str, content_type: &str) -> Item {
        let title = v
            .get("title")
            .filter(|t| !t.is_null())
            .or_else(|| v.get("meta").and_then(|m| m.get("name")))
            .map(val_str)
            .unwrap_or_default();
        Item {
            title,
            content_type: content_type.into(),
            url_slug: slug.into(),
            raw: v.clone(),
            ..Default::default()
        }
    }

    pub fn season_count(&self) -> u32 {
        self.seasons.keys().next_back().copied().unwrap_or(0)
    }

    pub fn season_numbers(&self) -> Vec<u32> {
        self.seasons.keys().copied().collect()
    }

    pub fn is_series(&self) -> bool {
        self.season_count() > 0
    }

    pub fn season(&self, n: u32) -> Option<&str> {
        self.seasons.get(&n).map(String::as_str)
    }

    pub fn display_title(&self) -> String {
        crate::text::hdec(&self.title)
    }
}

/// GET /hapi... with the site Referer; Err on any HTTP error.
pub fn get(http: &Http, path: &str) -> Result<String, ()> {
    http.get(
        &format!("{HICINE_BASE}{path}"),
        Some(&format!("{HICINE_BASE}/")),
        20,
    )
}

pub fn get_json(http: &Http, path: &str) -> Result<Value, ()> {
    let body = get(http, path)?;
    serde_json::from_str(&body).map_err(|_| ())
}

/// Read path: die when the endpoint fails.
pub fn fetch(http: &Http, path: &str) -> Value {
    match get_json(http, path) {
        Ok(v) => v,
        Err(_) => ui::die(&format!("API request failed: {path}")),
    }
}

/// Map a list response (top-level array or {items:[...]}) to catalogue items.
pub fn map_list(v: &Value, key: &str) -> Vec<Item> {
    let arr = if let Some(items) = v.get(key).and_then(Value::as_array) {
        items.clone()
    } else if let Some(items) = v.as_array() {
        items.clone()
    } else {
        Vec::new()
    };
    arr.iter().map(Item::from_map).collect()
}

fn option_key(g: &Value) -> String {
    match g.get("k") {
        Some(Value::Null) | Some(Value::Bool(false)) | None => g
            .get("zip")
            .and_then(Value::as_array)
            .and_then(|z| z.first())
            .and_then(|z| z.get("k"))
            .map(val_str)
            .unwrap_or_default(),
        Some(v) => val_str(v),
    }
}

/// Host token -> media URL through /hapi/dl + /hapi/go. Direct options are
/// probed (at most two) for range support; the first resolvable URL is the
/// fallback. When no option resolves at all, /hapi/stream (keyed by the
/// option's `ks` token) yields the web player URL `<gw>/?t=<t>`.
pub fn host_url(http: &Http, token: &str) -> Result<String, ()> {
    let dl = get_json(http, &format!("/hapi/dl?k={}", henc(token)))?;
    let opts = dl
        .get("options")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    let mut ordered: Vec<(bool, String, String)> = Vec::new();
    for o in &opts {
        if o.get("kind").and_then(Value::as_str) == Some("direct") {
            ordered.push((
                true,
                o.get("k").map(val_str).unwrap_or_default(),
                o.get("ks").map(val_str).unwrap_or_default(),
            ));
        }
    }
    for o in &opts {
        if o.get("kind").and_then(Value::as_str) != Some("direct") {
            ordered.push((
                false,
                o.get("k").map(val_str).unwrap_or_default(),
                o.get("ks").map(val_str).unwrap_or_default(),
            ));
        }
    }
    let mut fallback: Option<String> = None;
    let mut probes = 0;
    for (direct, k, _ks) in &ordered {
        if k.is_empty() {
            continue;
        }
        let Ok(v) = get_json(http, &format!("/hapi/go?k={}&m=u", henc(k))) else {
            continue;
        };
        let url = v.get("url").map(val_str).unwrap_or_default();
        if url.is_empty() || !is_http_url(&url) {
            continue;
        }
        if fallback.is_none() {
            fallback = Some(url.clone());
        }
        if *direct {
            if url.contains("googleusercontent.com") {
                return Ok(url);
            }
            probes += 1;
            if probes > 2 {
                continue;
            }
            if http.probe_code(&url, None, 3) == Some(206) {
                return Ok(url);
            }
        }
    }
    if let Some(url) = fallback {
        return Ok(url);
    }
    // Last resort: the stream endpoint needs `ks`, not `k`, and returns the
    // gateway base plus an opaque token for the browser player.
    for (_, _k, ks) in &ordered {
        if ks.is_empty() {
            continue;
        }
        let Ok(v) = get_json(http, &format!("/hapi/stream?k={}", henc(ks))) else {
            continue;
        };
        let gw = v.get("gw").map(val_str).unwrap_or_default();
        let t = v.get("t").map(val_str).unwrap_or_default();
        // gw is the next curl argument: never let provider data be an option.
        if is_http_url(&gw) && !t.is_empty() {
            return Ok(format!("{}/?t={}", gw.trim_end_matches('/'), henc(&t)));
        }
    }
    Err(())
}

/// "hapi:<group>:<ep|->" -> direct media URL.
pub fn token_url(http: &Http, token: &str) -> Result<String, ()> {
    let raw = token.strip_prefix("hapi:").ok_or(())?;
    let (grp, ep) = match raw.split_once(':') {
        Some((g, e)) if !g.is_empty() => (g, e),
        _ => return Err(()),
    };
    let v = get_json(http, &format!("/hapi/g?k={}", henc(grp)))?;
    let hosts: Vec<String> = if ep == "-" {
        v.get("items")
            .and_then(Value::as_array)
            .and_then(|a| a.first())
            .and_then(|i| i.get("hosts"))
            .and_then(Value::as_array)
            .map(|hs| {
                hs.iter()
                    .map(|h| h.get("k").map(val_str).unwrap_or_default())
                    .collect()
            })
            .unwrap_or_default()
    } else {
        let Ok(want) = ep.parse::<u64>() else {
            return Err(());
        };
        v.get("items")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter(|i| i.get("ep").and_then(Value::as_u64) == Some(want))
                    .filter_map(|i| i.get("hosts").and_then(Value::as_array))
                    .flatten()
                    .map(|h| h.get("k").map(val_str).unwrap_or_default())
                    .collect()
            })
            .unwrap_or_default()
    };
    let mut fallback: Option<String> = None;
    for hk in hosts {
        if hk.is_empty() {
            continue;
        }
        let Ok(url) = host_url(http, &hk) else {
            continue;
        };
        if fallback.is_none() {
            fallback = Some(url.clone());
        }
        if http.probe_code(&url, None, 3) == Some(206) {
            return Ok(url);
        }
    }
    fallback.ok_or(())
}

/// Resolve any worker URL: hapi tokens, vcloud tuples, or a plain URL.
pub fn resolve_stream_url(http: &Http, worker_url: &str) -> Option<String> {
    if worker_url.starts_with("hapi:") {
        return token_url(http, worker_url).ok();
    }
    if !is_http_url(worker_url) {
        return None;
    }
    let Some(vcloud) = vcloud_value(worker_url) else {
        // ?vcloud= present but empty is a dead placeholder.
        return if worker_url.contains("vcloud=") {
            None
        } else {
            Some(worker_url.to_string())
        };
    };
    let base = worker_url
        .split('?')
        .next()
        .unwrap_or("")
        .trim_end_matches('/');
    if base.is_empty() || !is_http_url(base) {
        return Some(worker_url.to_string());
    }

    let mut parsed: Option<Value> = None;
    for i in 0..5 {
        let body = http
            .get(
                &format!("{base}/api/links?vcloud={}", henc(&vcloud)),
                None,
                10,
            )
            .unwrap_or_default();
        if body.is_empty() {
            if i < 4 {
                std::thread::sleep(std::time::Duration::from_millis(500));
            }
            continue;
        }
        let Ok(v) = serde_json::from_str::<Value>(&body) else {
            // Bad payload: do not spin; fall back to the original URL.
            break;
        };
        let has_tokens = v
            .get("tokens")
            .and_then(Value::as_object)
            .is_some_and(|t| !t.is_empty());
        parsed = Some(v);
        if has_tokens {
            break;
        }
        if i < 4 {
            std::thread::sleep(std::time::Duration::from_millis(500));
        }
    }

    let Some(parsed) = parsed else {
        return Some(worker_url.to_string());
    };
    let Some(tokens) = parsed.get("tokens").and_then(Value::as_object) else {
        return Some(worker_url.to_string());
    };
    // Pick the first usable token entry (valid type name + non-empty ts/sig).
    let mut picked: Option<(String, String, String)> = None;
    for (k, e) in tokens {
        let ok_ty = !k.is_empty()
            && k.chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'));
        if !ok_ty {
            continue;
        }
        let ts = val_str(e.get("ts").unwrap_or(&Value::Null));
        let sig = val_str(e.get("sig").unwrap_or(&Value::Null));
        if !ts.is_empty() && !sig.is_empty() {
            picked = Some((k.clone(), ts, sig));
            break;
        }
    }
    let Some((ty, ts, sig)) = picked else {
        return Some(worker_url.to_string());
    };

    let go_url = format!(
        "{base}/go?type={}&vcloud={}&ts={}&sig={}",
        henc(&ty),
        henc(&vcloud),
        henc(&ts),
        henc(&sig)
    );
    match http.location(&go_url, 10) {
        Some(loc) if is_http_url(&loc) => Some(loc),
        _ => Some(worker_url.to_string()),
    }
}

fn vcloud_value(url: &str) -> Option<String> {
    let idx = url.rfind("vcloud=")?;
    let rest = &url[idx + "vcloud=".len()..];
    let val: String = rest
        .chars()
        .take_while(|c| *c != '&' && *c != ' ')
        .collect();
    if val.is_empty() {
        None
    } else {
        Some(val)
    }
}

/// Episode numbers for one group token.
pub fn group_eps(http: &Http, token: &str) -> Vec<u64> {
    match get_json(http, &format!("/hapi/g?k={}", henc(token))) {
        Ok(v) => v
            .get("items")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(|i| match i.get("ep") {
                        Some(Value::Number(n)) => n.as_u64(),
                        Some(Value::String(s)) => s.parse().ok(),
                        _ => None,
                    })
                    .collect()
            })
            .unwrap_or_default(),
        Err(_) => Vec::new(),
    }
}

/// Season text for one season, built from every quality group of the item.
pub fn season_text(http: &Http, item: &Item, sn: u32) -> Option<String> {
    let groups = groups_for(item, Some(sn));
    if groups.is_empty() {
        return None;
    }
    let mut gm: Vec<(String, String, String, Vec<u64>)> = Vec::new();
    for chunk in groups.chunks(4) {
        let mut part: Vec<(String, String, String, Vec<u64>)> = std::thread::scope(|s| {
            let handles: Vec<_> = chunk
                .iter()
                .cloned()
                .map(|(gk, gq, gz)| {
                    s.spawn(move || {
                        let eps = group_eps(http, &gk);
                        (gk, gq, gz, eps)
                    })
                })
                .collect();
            handles.into_iter().filter_map(|h| h.join().ok()).collect()
        });
        gm.append(&mut part);
    }
    let mut nums: BTreeSet<u64> = BTreeSet::new();
    for (_, _, _, eps) in &gm {
        nums.extend(eps.iter().copied());
    }
    let mut out = String::new();
    if !nums.is_empty() {
        for ep in nums {
            let variants: Vec<String> = gm
                .iter()
                .filter(|(_, _, _, eps)| eps.contains(&ep))
                .map(|(gk, gq, gz, _)| format!("hapi:{gk}:{ep},{gz},{gq}"))
                .collect();
            if variants.is_empty() {
                continue;
            }
            out.push_str(&format!("Episode {ep} : {}\n", variants.join(" : ")));
        }
        return Some(out.trim_end_matches('\n').to_string());
    }
    if let Some((gk, gq, gz, _)) = gm.first() {
        out = format!("Season {sn} : hapi:{gk}:-,{gz},{gq}");
    }
    if out.is_empty() {
        None
    } else {
        Some(out)
    }
}

fn groups_for(item: &Item, season: Option<u32>) -> Vec<(String, String, String)> {
    let Some(groups) = item.raw.get("groups").and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for g in groups {
        let gs = g.get("season");
        let this_season = match gs {
            Some(Value::Null) | None => None,
            Some(v) => v.as_u64().or_else(|| val_str(v).parse().ok()),
        };
        if this_season != season.map(u64::from) {
            continue;
        }
        let k = option_key(g);
        if k.is_empty() || !seen.insert(k.clone()) {
            continue;
        }
        let q = g.get("quality").map(val_str).unwrap_or_default();
        let z = g.get("size").map(val_str).unwrap_or_default();
        out.push((k, q, z));
    }
    out
}

/// Merge the title payload into the item, then derive links/season texts.
pub fn enrich_from(http: &Http, item: &mut Item, t: Value) -> bool {
    item.raw = merge(item.raw.clone(), t);
    let id = {
        let s = item.raw.get("url_slug").map(val_str).unwrap_or_default();
        if !s.is_empty() {
            s
        } else {
            item.raw.get("id").map(val_str).unwrap_or_default()
        }
    };
    if !id.is_empty() {
        item.url_slug = id;
    }
    if item.title.is_empty() {
        item.title = item
            .raw
            .get("title")
            .filter(|t| !t.is_null())
            .or_else(|| item.raw.get("meta").and_then(|m| m.get("name")))
            .map(val_str)
            .unwrap_or_default();
    }
    if item.url_slug.is_empty() {
        return false;
    }
    let kind = item
        .raw
        .get("kind")
        .map(val_str)
        .unwrap_or_else(|| "movie".into());
    if kind == "series" {
        let seasons: BTreeSet<u32> = item
            .raw
            .get("groups")
            .and_then(Value::as_array)
            .map(|groups| {
                groups
                    .iter()
                    .filter_map(|g| g.get("season"))
                    .filter(|s| !s.is_null())
                    .filter_map(|s| s.as_u64().or_else(|| val_str(s).parse().ok()))
                    .map(|n| n as u32)
                    .collect()
            })
            .unwrap_or_default();
        let season_list: Vec<u32> = seasons.into_iter().collect();
        // Four seasons at a time: a 20-season show is 60 requests, and one
        // request after another is a long wait before anything is shown.
        for chunk in season_list.chunks(4) {
            let texts: Vec<(u32, Option<String>)> = {
                let item_ref: &Item = item;
                let http_ref: &Http = http;
                std::thread::scope(|s| {
                    let handles: Vec<(u32, _)> = chunk
                        .iter()
                        .map(|&sn| (sn, s.spawn(move || season_text(http_ref, item_ref, sn))))
                        .collect();
                    handles
                        .into_iter()
                        .map(|(sn, h)| (sn, h.join().ok().flatten()))
                        .collect()
                })
            };
            for (sn, text) in texts {
                let Some(text) = text else { continue };
                if text.starts_with("Season ") {
                    item.season_zip.push_str(&text);
                    item.season_zip.push('\n');
                }
                item.seasons.insert(sn, text);
            }
        }
        return true;
    }
    let groups = groups_for(item, None);
    let links: Vec<String> = groups
        .iter()
        .filter(|(k, _, _)| !k.is_empty())
        .map(|(k, q, z)| format!("hapi:{k}:-,{q},{z}"))
        .collect();
    if links.is_empty() {
        return false;
    }
    item.links = links.join("\n");
    true
}

/// Fetch /hapi/t for the item and enrich it.
pub fn enrich_item(http: &Http, item: &mut Item) -> bool {
    if item.url_slug.is_empty() {
        return false;
    }
    let Ok(t) = get_json(http, &format!("/hapi/t?c={}", henc(&item.url_slug))) else {
        return false;
    };
    enrich_from(http, item, t)
}

fn merge(a: Value, b: Value) -> Value {
    match (a, b) {
        (Value::Object(mut x), Value::Object(y)) => {
            for (k, v) in y {
                x.insert(k, v);
            }
            Value::Object(x)
        }
        (_, b) => b,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    const FAKE: &str = r#"#!/bin/sh
url=""
for a in "$@"; do case "$a" in http*) url="$a" ;; esac; done
printf '%s\n' "$url" >> '@LOG@'
case "$url" in
  *dl*k=hz2*)     printf '%s' '{"options":[{"kind":"direct","k":"deadgo","ks":"goodks"}]}' ;;
  *dl*k=hz*)      printf '%s' '{"options":[{"kind":"direct","k":"oz"}]}' ;;
  *dl*k=evil*)    printf '%s' '{"options":[{"kind":"direct","k":"oevil"}]}' ;;
  *go*k=deadgo*)  : ;;
  *stream*k=goodks*) printf '%s' '{"t":"tok","gw":"https://stream.test/"}' ;;
  *go*k=oz*)      printf '%s' '{"url":"https://cdn.test/oz.mkv"}' ;;
  *go*k=oevil*)   printf '%s' '{"url":"--config=/tmp/pwn"}' ;;
  *go*type=t1*)   printf 'HTTP/2 302\r\nLocation: https://cdn.test/real.m3u8\r\n' ;;
  *api/links*)    printf '%s' '{"tokens":{"t1":{"ts":"1&x=2","sig":"a#b"}}}' ;;
  *g*k=gs1a*)     printf '%s' '{"items":[{"ep":1},{"ep":2}]}' ;;
  *g*k=gs1b*)     printf '%s' '{"items":[{"ep":1},{"ep":2}]}' ;;
  *g*k=gz2*)      printf '%s' '{"items":[]}' ;;
  *g*k=gz*)       printf '%s' '{"items":[{"ep":1,"hosts":[{"k":"hz"}]}]}' ;;
  *cdn.test/oz.mkv*) printf '206' ;;
esac
"#;

    fn fake_curl(dir: &std::path::Path) -> std::path::PathBuf {
        let script = dir.join("curl");
        let body = FAKE.replace("@LOG@", &dir.join("calls").display().to_string());
        let mut f = std::fs::File::create(&script).unwrap();
        f.write_all(body.as_bytes()).unwrap();
        drop(f);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        script
    }

    #[test]
    fn hicine_chain_with_fake_curl() {
        let dir = std::env::temp_dir().join(format!("vicine-rs-chain-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let script = fake_curl(&dir);
        std::env::set_var("VICINE_CURL", &script);
        let http = Http::new();

        // series enrichment: merged variants + archive fallback
        let t: Value = serde_json::from_str(
            r#"{"kind":"series","groups":[
                {"season":1,"quality":"720p","size":"1GB","k":"gs1a"},
                {"season":1,"quality":"720p","size":"1GB","k":"gs1a"},
                {"season":1,"quality":"1080p","size":"2GB","k":"gs1b"},
                {"season":2,"quality":"720p","size":"2GB","k":"gz2"}]}"#,
        )
        .unwrap();
        let mut item = Item {
            title: "Series".into(),
            content_type: "series".into(),
            url_slug: "s".into(),
            raw: serde_json::json!({"title":"Series","contentType":"series","url_slug":"s"}),
            ..Default::default()
        };
        assert!(enrich_from(&http, &mut item, t));
        let s1 = item.season(1).unwrap().to_string();
        assert_eq!(s1.matches("Episode").count(), 2, "{s1}");
        assert!(
            s1.contains("Episode 1 : hapi:gs1a:1,1GB,720p : hapi:gs1b:1,2GB,1080p"),
            "{s1}"
        );
        assert_eq!(item.season(2).unwrap(), "Season 2 : hapi:gz2:-,2GB,720p");

        // lazy token chain g -> dl -> go -> 206 probe
        assert_eq!(
            token_url(&http, "hapi:gz:1").unwrap(),
            "https://cdn.test/oz.mkv"
        );

        // vcloud tuple: ts/sig are encoded before they reach the go query
        assert_eq!(
            resolve_stream_url(&http, "https://worker.test/watch?vcloud=v1").unwrap(),
            "https://cdn.test/real.m3u8"
        );
        let log = std::fs::read_to_string(dir.join("calls")).unwrap();
        assert!(log.contains("ts=1%26x%3D2&sig=a%23b"), "{log}");

        // provider URL that is not http(s) never becomes a probe target
        assert!(host_url(&http, "evil").is_err());

        // go gives nothing -> stream fallback keyed by ks
        assert_eq!(
            host_url(&http, "hz2").unwrap(),
            "https://stream.test/?t=tok"
        );

        std::env::remove_var("VICINE_CURL");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn season_text_merges_quality_groups() {
        let dir = std::env::temp_dir().join(format!(
            "vicine-rs-season-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .subsec_nanos()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let script = fake_curl(&dir);
        let http = Http {
            curl: script.to_string_lossy().into_owned(),
        };
        let item = Item {
            raw: serde_json::json!({"groups":[
                {"season":1,"quality":"720p","size":"1GB","k":"gs1a"},
                {"season":1,"quality":"1080p","size":"2GB","k":"gs1b"}
            ]}),
            ..Default::default()
        };
        let s1 = season_text(&http, &item, 1).unwrap();
        assert!(
            s1.contains("Episode 1 : hapi:gs1a:1,1GB,720p : hapi:gs1b:1,2GB,1080p"),
            "{s1}"
        );
        assert!(
            s1.contains("Episode 2 : hapi:gs1a:2,1GB,720p : hapi:gs1b:2,2GB,1080p"),
            "{s1}"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }
}
