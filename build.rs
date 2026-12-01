fn main() {
    println!(
        "cargo:rustc-env=BUILD_TARGET={}",
        std::env::var("TARGET").unwrap()
    );

    for entry in std::fs::read_dir("localization").unwrap() {
        let path = entry.unwrap().path().join("messages.ftl");
        println!("cargo::rerun-if-changed={}", path.display(),);
        check_fluent_file(&path);
    }

    // Only compiled when the build host is Windows; cross-compiling to Windows
    // from another host simply ships without an embedded icon.
    #[cfg(windows)]
    embed_windows_resources();
}

#[cfg(windows)]
fn embed_windows_resources() {
    println!("cargo::rerun-if-changed=icons/forgejo-cli.ico");

    let version = std::env::var("CARGO_PKG_VERSION").unwrap_or_default();
    let mut res = winresource::WindowsResource::new();
    res.set_icon("icons/forgejo-cli.ico");
    res.set("ProductName", "Forgejo CLI");
    res.set("FileDescription", "Forgejo CLI");
    res.set("CompanyName", "Forgejo CLI contributors");
    res.set("LegalCopyright", "Apache-2.0 OR MIT");
    res.set("OriginalFilename", "forgejo-cli.exe");
    res.set("ProductVersion", &version);
    res.set("FileVersion", &version);

    if let Some(numeric) = numeric_version(&version) {
        res.set_version_info(winresource::VersionInfo::FILEVERSION, numeric);
        res.set_version_info(winresource::VersionInfo::PRODUCTVERSION, numeric);
    }

    if let Err(err) = res.compile() {
        // A missing resource compiler should not make `cargo test` unusable.
        println!("cargo::warning=failed to embed the Windows icon: {err}");
    }
}

/// Turns `0.7.0+win.3` into the 64-bit `0.7.0.3` resource version.
#[cfg(windows)]
fn numeric_version(version: &str) -> Option<u64> {
    let (core, build) = version.split_once('+').unwrap_or((version, ""));
    let mut parts = core.split('.').map(|part| part.parse::<u16>().ok());
    let major = parts.next()??;
    let minor = parts.next()??;
    let patch = parts.next()??;
    let build = build
        .strip_prefix("win.")
        .and_then(|n| n.parse::<u16>().ok())
        .unwrap_or(0);
    Some(((major as u64) << 48) | ((minor as u64) << 32) | ((patch as u64) << 16) | build as u64)
}

fn check_fluent_file(path: &std::path::Path) {
    let file = match std::fs::read_to_string(path) {
        Ok(file) => file,
        Err(e) => {
            println!("cargo::error=failed to load {}: {e}", path.display());
            return;
        }
    };
    if let Err((_, errs)) = fluent_syntax::parser::parse(file.as_str()) {
        let pre = "cargo::error=";
        let red = "\x1b[91m";
        let blue = "\x1b[94m";
        let bold = "\x1b[1m";
        let reset_fg = "\x1b[39m";
        let reset = "\x1b[0m";
        for err in errs {
            println!("{pre}{red}{bold}error{reset_fg}: {}{reset}", err.kind);
            let line_number = &file[..err.pos.start].lines().count() + 1;
            println!("{pre} {blue}-->{reset} {}:{line_number}", path.display());
            if let Some(slice) = err.slice {
                let mut current_offset = slice.start;
                println!("{pre}  {bold}{blue}|{reset}");
                let mut has_last_line = false;
                for line in file[slice].trim().lines() {
                    has_last_line = false;
                    println!("{pre}  {bold}{blue}|{reset} {line}");
                    if err.pos.start < current_offset + line.len() && err.pos.end > current_offset {
                        let spaces = err.pos.start.saturating_sub(current_offset);
                        let arrows = (err.pos.end - current_offset).min(line.len()) - spaces;
                        println!(
                            "{pre}  {bold}{blue}|{reset} {:spaces$}{bold}{red}{:^<arrows$}{reset}",
                            "", ""
                        );
                        has_last_line = true;
                    }
                    current_offset += line.len() + 1;
                }
                if !has_last_line {
                    println!("{pre}  {bold}{blue}|{reset}");
                }
                println!("{pre}");
            }
        }
    }
}
