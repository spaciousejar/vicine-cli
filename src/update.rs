// Self-management for a compiled binary: there is no script to swap, so
// -U points at the package manager; --uninstall removes the binary itself.

use crate::http::read_line;
use crate::ui::{self, col};

pub fn update_script() -> ! {
    ui::warn(concat!(
        "This is the compiled Rust build of vicine: there is no script to replace. ",
        "Update it through your package manager, or rebuild from the source tree ",
        "(cargo install --path .)"
    ));
    std::process::exit(0);
}

pub fn uninstall_self() -> ! {
    let exe = std::env::current_exe().unwrap_or_else(|_| ui::die("Cannot locate installed binary"));
    print!(
        "\n  {}Remove {}?{} [y/N] ",
        col(ui::C_YELLOW),
        exe.display(),
        col(ui::C_RESET)
    );
    let _ = std::io::Write::flush(&mut std::io::stdout());
    let yn = read_line();
    if !matches!(yn.as_str(), "y" | "Y" | "yes" | "YES") {
        ui::warn("Uninstall cancelled.");
        std::process::exit(0);
    }
    match std::fs::remove_file(&exe) {
        Ok(()) => ui::ok(&format!("Uninstalled {}", exe.display())),
        Err(_) => ui::die(&format!(
            "Uninstall failed: cannot remove {} — check permissions.",
            exe.display()
        )),
    }
    std::process::exit(0);
}
