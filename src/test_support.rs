// Helpers shared by unit tests. Test-only: never compiled into the binary.

use crate::config::Ctx;
use crate::http::Http;
use crate::ui::MenuCfg;
use std::path::{Path, PathBuf};

/// A Ctx wired to `curl` with every interactive default kept deterministic.
pub fn ctx(curl: &str) -> Ctx {
    let tmp = temp_dir("ctx");
    Ctx {
        quality: "best".into(),
        requested_eps: String::new(),
        select_nth: None,
        exit_after_play: "0".into(),
        no_detach: "1".into(),
        info_only: false,
        download_all_mode: false,
        download_dir: tmp.clone(),
        dl_jobs: 1,
        menu: MenuCfg {
            program: "fzf".into(),
            extra: Vec::new(),
            multi: Vec::new(),
        },
        player_function: "mpv".into(),
        anime_mode: "dub".into(),
        histfile: tmp.join("history"),
        browse_page: 1,
        browse_limit: 1000,
        browse_type: String::new(),
        browse_collection: String::new(),
        query: String::new(),
        resume_season: None,
        resume_ep: None,
        backup_used: false,
        pc_rc: 0,
        in_chain: false,
        http: Http { curl: curl.into() },
    }
}

/// A fresh temp directory for one test (tags must be unique per test).
pub fn temp_dir(tag: &str) -> PathBuf {
    let d = std::env::temp_dir().join(format!("vicine-rs-{tag}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    d
}

/// Write an executable stub program.
pub fn stub(dir: &Path, name: &str, body: &str) -> PathBuf {
    let p = dir.join(name);
    std::fs::write(&p, body).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
    }
    p
}
