# AGENTS.md

Instructions for AI agents working in this repository.

## 0. Status snapshot (2026-11-27)

Branch `windows`, based on upstream `v0.7.0`. Substantive commits:

- Windows fork: installer, git credential helper, atomic token store
- Windows installer pipeline and release docs
- Windows icon assets embedded in the executable and used by the installer
- docs/formatting commit that added this status section and moved the `auth.rs`
  tests to the end of the file

Verified on the build host:

| Check | Result |
|---|---|
| `cargo test --release` | 13 passed |
| `scripts\smoke-test.ps1` | 13/13 checks |
| `scripts\build.ps1` | tests → binary → completions → installer → `dist\SHA256SUMS` |
| Installer, fresh install | exit 0; `C:\Program Files\Forgejo CLI` |
| Installer, in-place upgrade | exit 0; one PATH entry; one uninstall entry |
| `fj.exe` | hardlink to `forgejo-cli.exe` (`fsutil hardlink list` confirms) |
| System PATH | entry present, value kind still `ExpandString` |
| Start Menu | Help, website, Uninstall |
| Icons | `forgejo-cli.exe` resource, setup exe, shortcuts, uninstaller |
| `forgejo-cli --version` | `0.7.0+win.3` |
| Fresh-PATH resolution | both `forgejo-cli` and `fj` resolve |

Current artifacts (rebuild to refresh hashes):

```
dist\forgejo-cli-0.7.0-windows-x86_64-setup.exe
target\release\forgejo-cli.exe
dist\SHA256SUMS
```

Build host: Rust 1.100.0 `x86_64-pc-windows-msvc`, Visual Studio 18,
git 2.55.0, Inno Setup 6.7.3 at
`%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe`. No MSYS2/GNU toolchain, so
local builds are MSVC.

Still open: clean-VM install test, Authenticode signing, `NOTICE` file, pushing
the fork.

## 1. What this project is

A Windows-focused fork of [`forgejo-cli`](https://codeberg.org/forgejo-contrib/forgejo-cli) (`fj`) — a `gh`-style command-line client for Forgejo instances. Upstream is Rust, dual-licensed Apache-2.0 OR MIT.

This fork adds:

- gh-parity git auth: `auth setup-git`, `auth git-credential`, `auth status`
- an all-users Inno Setup installer with system PATH integration
- Windows hardening: atomic token store, PowerShell completions, safe PATH edits

The Forgejo **server** source is a separate checkout and is reference-only. Never modify it from this repository.

## 2. Scope

In scope:

- `auth login`, `auth add-token`, `auth use-ssh`, `auth setup-git`, `auth status`, `auth git-credential`
- `repo clone`, `pr checkout`, and the existing repo/PR/issue/org/release/tag/wiki/milestone/actions commands
- installer, shell completions, documentation

Out of scope unless explicitly requested:

- `commit`/`push`/`pull` wrapper commands — the decision is gh parity: let git do git
- server-side code, Forgejo database, Actions runner
- breaking Linux/macOS builds or the upstream patch flow
- publishing to crates.io

## 3. Repository layout

| Path | Purpose |
|---|---|
| `src/main.rs` | CLI entry, global `--host`/`-H`, `--cwd`/`-C`, `--style`, command routing, `host_name()` |
| `src/auth.rs` | auth subcommands, OAuth flow, client-id lookup, git credential protocol handler |
| `src/keys.rs` | token store (`keys.json`), `LoginInfo`, host lookup, save/load |
| `src/repo.rs` | repo commands, `repo clone`, `RepoInfo::get_current`, git URL selection |
| `src/prs.rs` | PR commands, `pr checkout`, AGit PR creation |
| `src/issues.rs` | issue commands and templates |
| `src/org.rs`, `src/user.rs` | org/team and user commands |
| `src/release.rs`, `src/tag.rs`, `src/wiki.rs`, `src/milestones.rs`, `src/actions.rs` | remaining command groups |
| `src/completion.rs` | shell completions; `bin_name` defaults to `forgejo-cli` (fork fix; upstream used `fj`) |
| `src/localization.rs` | Fluent bundle setup, locale selection, `ftl_*`/`h!`/`lh!` macros |
| `localization/en-US/messages.ftl` | canonical user-facing strings, embedded via `include_str!` |
| `localization/<lang>/messages.ftl` | translations, gated behind `locale.<lang>` Cargo features |
| `installer/installer.iss` | Inno Setup script: files, PATH, `fj` hardlink, Start Menu, uninstall |
| `icons/` | `logo.svg` source plus generated `forgejo-cli.ico`/`.png` and wizard art; `make-icons.py` regenerates them |
| `scripts/build.ps1` | one-shot build: tests, binary, completions, installer, `SHA256SUMS` |
| `scripts/smoke-test.ps1` | end-to-end auth test with a throwaway `keys.json` and git config |
| `scripts/publish-windows.ps1` | uploads installer + checksums to a release (CI) |
| `rust-toolchain.toml` | pins stable with rustfmt/clippy |
| `WINDOWS.md` | user-facing install and setup guide (shipped in the installer) |
| `RELEASE.md` | build prerequisites, CI, signing, manual install checklist |
| `.woodpecker/` | CI. `publish.yml` builds the archives, `windows-installer.yml` builds the installer on a Windows agent |
| `.forgejo/` | issue/PR templates and `renovate.json` — **do not delete this directory** |

## 4. Toolchain

- Rust 1.85+ (edition 2024). Pin with `rust-toolchain.toml`.
- Windows target: `x86_64-pc-windows-msvc` for local and release builds (the build host has Visual Studio). Upstream releases use `x86_64-pc-windows-gnu`; keep the code buildable on both and do not introduce MSVC-only APIs without a `cfg`.
- Windows build prerequisites: Rust stable with the MSVC target and Visual Studio Build Tools; or MSYS2 with `mingw-w64-x86_64-gcc` for the GNU target.
- Installer: Inno Setup 6.3+ (for `{autopf}`).

## 5. Commands

Build (Windows):

```sh
cargo build --release
```

Build (GNU target, matching upstream releases):

```sh
rustup target add x86_64-pc-windows-gnu
cargo build --release --target x86_64-pc-windows-gnu --features update-check
```

Build everything (tests, completions, installer, checksums):

```sh
powershell -ExecutionPolicy Bypass -File scripts\build.ps1
```

Lint and test:

```sh
cargo fmt --all --check
cargo clippy --all-targets -- -D warnings
cargo test
typos
```

Installer:

```sh
iscc installer/installer.iss
```

End-to-end auth test (uses a temporary `keys.json` and git config):

```sh
powershell -ExecutionPolicy Bypass -File scripts\smoke-test.ps1
```

Upload installer assets to a release (CI only; needs `CI_*` env vars and `TOKEN`):

```sh
powershell -ExecutionPolicy Bypass -File scripts\publish-windows.ps1
```

## 6. Upstream facts to preserve

Upstream behaviors, and how this fork handles them. Read the code before changing any of them.

1. **Host keys are URL fragments, not bare hostnames.** `host_name()` in `src/main.rs` returns `url[BeforeHost..AfterPath]`, i.e. `host[:port][/subpath]`. On a sub-path install the key is `git.example.com:3000/forgejo`, not `git.example.com:3000`.
2. **Keys often carry a trailing slash.** URLs normalized to a directory (`https://host/`, `https://host/sub/`) yield keys like `host/` and `host/sub/`. Upstream `get_login()` does an exact `BTreeMap` lookup, so `auth logout` required the exact string. **Fork fix:** `normalize_host_key()` trims trailing `/`, `lookup_login_key()` tries exact then the longest path-boundary prefix, and `get_login`/`deref_alias` normalize both sides. Keep new code on those helpers.
3. **The token store has two locations.** Current: `ProjectDirs::from("", "forgejo-cli", "forgejo-cli").data_dir()/keys.json` → `%APPDATA%\forgejo-cli\forgejo-cli\data\keys.json`. Legacy fallback: `ProjectDirs::from("", "Cyborus", "forgejo-cli").data_dir()/keys.json`, migrated on first load. Keep both paths working.
4. **`KeyInfo::save` truncated in place** upstream and set mode `0o600` on unix only. **Fork fix:** serialize first, write a same-directory temp file, `sync_all`, then rename over the original. Do not reintroduce an in-place write.
5. **OAuth client IDs come from the legacy `Cyborus` config dir**, `.../Cyborus/forgejo-cli/config/client_ids`, plus `/etc/fj/client_ids` on unix, plus a built-in table (codeberg.org, code.forgejo.org, disroot, etc.). Self-hosted instances are absent, so `auth login` prints the applications URL instead.
6. **OAuth redirect is hard-coded** to `http://127.0.0.1:26218/` (client and listener).
7. **`auth add-token`, `auth login`, `auth use-ssh`, and `repo` commands resolve the host through `RepoInfo::get_current`.** That needs one of: a git repo with a usable remote, the global `-H/--host`, or `FJ_FALLBACK_HOST`. `forgejo-cli -H https://git.example.com auth add-token` must work from any directory.
8. **`auth add-token` refused to overwrite an existing host** upstream and printed "already exists". **Fork fix:** `--force` replaces the token; the positional token argument stays optional so the interactive prompt still works.
9. **Locale detection reads `LC_MESSAGES`/`LANG` only**, so Windows users always get `en-US`. Document this; add Windows locale detection only if asked.
10. **The Cargo package is named `forgejo-cli`.** Upstream's `[[bin]]` was `fj`; this fork names it `forgejo-cli` and ships `fj.exe` as an installed alias. `USER_AGENT` uses `CARGO_PKG_NAME`/`CARGO_PKG_VERSION`/`CARGO_PKG_REPOSITORY`, so the package name still drives the HTTP user agent.
11. **clap's shell names are not the marketing names.** The completion generator accepts `bash`, `elvish`, `fish`, `power-shell`, `zsh`, `nushell`. PowerShell is **`power-shell`**; `completion powershell` is rejected with a "did you mean" hint.

## 7. Invariants — do not break

1. `auth git-credential` writes **only** git credential-protocol lines to stdout (`username=...`, `password=...`, blank line). Nothing else. Diagnostics go to stderr. Exit 0 with no output when no credential matches, so git can fall back.
2. Never print or log tokens. Redact them in errors and debug output.
3. `keys.json` writes must be atomic: serialize first, write to a unique temp file in the same directory, fsync where practical, then rename over the original (`std::fs::rename` maps to `MoveFileExW(MOVEFILE_REPLACE_EXISTING)` on Windows). Never truncate in place. Preserve mode `0o600` on unix.
4. PATH edits must be idempotent, preserve `REG_EXPAND_SZ`, append only, and remove only the exact `{app}` entry on uninstall. Use Inno Setup `[Code]` plus `ChangesEnvironment=yes`; never `setx` or a `[Registry]` overwrite.
5. Keep the `fj` alias working: install `forgejo-cli.exe` and create `fj.exe` as a hardlink, falling back to a copy. Uninstall removes both.
6. Do not rename the Cargo package (`forgejo-cli`); it drives `USER_AGENT` and config paths. Only the `[[bin]]` name changes.
7. `src/completion.rs` must default `bin_name` to `forgejo-cli`, not `fj`.
8. Every new user-facing string goes in `localization/en-US/messages.ftl`. Do not hardcode English in `println!`/`eprintln!`.
9. Keep fork-specific changes isolated in new files/functions where possible, so upstream releases rebase cleanly.
10. Do not add dependencies without justification; keep licenses Apache-2.0/MIT compatible.
11. `keys.json` loading must strip a UTF-8 BOM (`strip_bom` in `src/keys.rs`). PowerShell 5.1's `Set-Content -Encoding utf8` writes one, and `serde_json` rejects it.
12. The credential helper must never fail a git operation: if an OAuth refresh errors, print to stderr and exit 0 with no output so git can prompt or try another helper.
13. `auth git-credential store` and `erase` stay no-ops. The token store is the source of truth; git must never overwrite it.
14. Never delete the `.forgejo/` directory wholesale. It holds the issue/PR templates and `renovate.json`; CI lives in `.woodpecker/`. Remove individual files only.

## 8. Windows-specific rules

- Git for Windows runs `!` credential helpers through `sh`. Write the helper as:
  `!"C:/Program Files/Forgejo CLI/forgejo-cli.exe" auth git-credential`
  Use forward slashes and double quotes. Test paths containing spaces.
- Resolve the helper path with `std::env::current_exe()`, canonicalize, and convert `\` to `/`.
- Write the git config key from the normalized host key: `credential.https://<host[:port][/subpath]>.helper`. Git applies it to every repo URL under that prefix.
- Token store location is decided by `directories::ProjectDirs::from("", "forgejo-cli", "forgejo-cli").data_dir()`, i.e. `%APPDATA%\forgejo-cli\forgejo-cli\data\keys.json` on Windows. Do not move it without a migration path; keep reading the legacy `Cyborus` location.
- OAuth login binds `127.0.0.1:26218`. Self-hosted instances usually lack a client ID; make `auth add-token` the documented default.
- libgit2 on Windows uses the native HTTP/TLS stack. Document `HTTPS_PROXY` and `http.sslCAInfo` for corporate proxies and self-signed certificates.
- Use `std::process::Command` with argument arrays. Avoid `cmd /c` and manual quoting.
- Do not rely on `$HOME`; use `directories`.
- Recommend `git config --global core.longpaths true` in docs; do not silently change user git config beyond the credential helper.

## 9. Auth and credential design

Flow:

1. `auth add-token` (PAT) or `auth login` (OAuth) stores a token in `keys.json`.
2. `auth setup-git` writes, per host:
   `git config --global credential.https://<host>.helper '!"<abs exe path>" auth git-credential'`
   Support `--local` and `--unset`.
3. Plain `git clone/push/pull` invokes the helper:
   - stdin: `protocol=`, `host=`, `path=`, blank line
   - stdout on `get`: `username=forgejo-cli`, `password=<token>`
   - `store`/`erase`: no-op
4. Host matching in the helper: build `format!("{host}/{path}")` from stdin, trim trailing `/` and a trailing `.git`, then pick the **longest** `KeyInfo.hosts` key that matches at a path boundary. Upstream `get_login()` is exact-match only, so this logic is new.
5. OAuth tokens are refreshed when expired (upstream refreshes 60s early), then persisted atomically.
6. `auth status` reports host, auth type, expiry, and whether the git helper is configured. It must never print the token.

Required PAT scopes: `write:repository` (plus `read:user` for `whoami`). `auth status` is local-only and never calls the API.

## 10. Installer rules

Implemented in `installer/installer.iss` (Inno Setup 6.3+; tested with 6.7.3).

- `AppName=Forgejo CLI`, `DefaultDirName={autopf}\Forgejo CLI`, `PrivilegesRequired=admin`, `ArchitecturesAllowed=x64compatible`, `ArchitecturesInstallIn64BitMode=x64compatible`, `WizardStyle=modern`.
- `AppId={{6F0F3C1E-7B2A-4C55-9A3E-2D9B1F4C8E11}` — keep it stable so upgrades replace in place instead of stacking installs.
- Icons come from `icons\`: `SetupIconFile` (setup exe), `WizardImageFile`/`WizardSmallImageFile` (modern wizard), and the icon embedded in `forgejo-cli.exe`. `UninstallDisplayIcon` points at `{app}\forgejo-cli.exe`, so the uninstaller entry and the uninstaller binary both use the same artwork. Shortcuts inherit the target's icon, so no `IconFilename` overrides are needed.
- The exe icon and version info are embedded by `build.rs` through `winresource`, a target-scoped build-dependency (`[target.'cfg(windows)'.build-dependencies]`). `winresource` locates `rc.exe` via the Windows SDK registry keys, so a plain PowerShell session works; a failure only prints a `cargo::warning` instead of breaking `cargo test`. The embed is `#[cfg(windows)]` (build host), so cross-compiling to Windows from Linux ships without an icon.
- Install: `forgejo-cli.exe`, `fj.exe` (hardlink, `CopyFile` fallback), `LICENSE-APACHE`, `LICENSE-MIT`, `WINDOWS.md`, `completions\forgejo-cli.ps1`. `LicenseFile` is `LICENSE-MIT`.
- PATH: `[Tasks] addtopath` (default on) plus `ChangesEnvironment=yes`. Read with `RegQueryStringValue`, append only if `PathContains` is false, write with `RegWriteExpandStringValue` so the value stays `REG_EXPAND_SZ`. Inno expands variables on read; do **not** use `RegWriteStringValue`, which silently converts PATH to `REG_SZ`.
- Inno Pascal Script has no `Pointer` type: do not call `RegGetValueW` directly. Use the built-in registry functions.
- Alias: `CreateHardLinkW` from `kernel32.dll`; fall back to `CopyFile` on non-NTFS volumes and network shares, with a message telling the user to use `forgejo-cli`.
- Start Menu: Help (`--help`), website, Uninstall. Do **not** edit `$PROFILE` from an all-users installer (it would only affect the installing account); document dot-sourcing in `WINDOWS.md`.
- `VersionInfoVersion={#AppVersion}.0` — Inno requires four numeric components.
- Silent: `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`; skip the PATH task with `/MERGETASKS="!addtopath"`.
- Uninstall: remove the exact PATH entry, `fj.exe`, and `completions\`; keep `%APPDATA%\forgejo-cli` so a reinstall keeps logins.
- Docs are embedded. **Rebuild the installer after any `WINDOWS.md` edit**, or the shipped copy is stale.
- Sign the binary before compiling, then sign the setup executable, with `signtool` when a certificate is available.

## 11. Testing

Automated, from the repo root:

| Command | Covers |
|---|---|
| `cargo test --release` | 13 unit tests |
| `powershell -ExecutionPolicy Bypass -File scripts\smoke-test.ps1` | auth end-to-end |
| `cargo fmt --all --check` | formatting |
| `cargo clippy --all-targets -- -D warnings` | lints |
| `typos` | spelling |

Last run (2026-11-27): `cargo fmt --all --check`, `cargo test --release` (13
passed), and `cargo clippy --all-targets -- -D warnings` are green. `typos` is
not installed on the build host; CI runs it from
`codeberg.org/cyborus/typos:latest` (`.woodpecker/check-typos.yml`). Upstream CI
runs plain `cargo clippy`; this fork requires `-D warnings`, so fix warnings
locally before pushing.

Note: `cargo clippy ... 2>&1 | Select-Object -Last N` makes PowerShell 5.1 print
a `NativeCommandError` even on success. Trust `$LASTEXITCODE` (0) and the
`Finished` line, not the red text.

Unit tests (`src/auth.rs`, `src/keys.rs`):

- credential input: `protocol`/`host`/`path` lines, and a `url=` line with a port
- `credential_needle`: keeps the sub-path, drops `.git`, tolerates an empty path
- `is_our_helper`: matches `!"..." auth git-credential`, rejects other helpers
- host lookup: exact match ignores a trailing slash, sub-path matches only on a
  path boundary, longest prefix wins, unrelated hosts do not match
- UTF-8 BOM stripping

`scripts\smoke-test.ps1` backs up any real `keys.json`, writes a temporary one,
and points git at a temporary global config via `GIT_CONFIG_GLOBAL`. It checks:

- `get` returns only `username=` / `password=` lines
- `host:port/subpath` matching
- unknown host and non-HTTP protocol produce no output
- `auth status` lists the host without leaking the token
- `auth setup-git` writes the helper, is idempotent, and `--unset` removes it
- `auth list` lists hosts

Manual matrix (not automated; needs a live instance):

- cmd.exe, Windows PowerShell 5.1, PowerShell 7.
- PAT, OAuth (where available), expired-token refresh, wrong token, no token.
- `clone`, commit, `push`, `pull`, force-push, `pr checkout`, AGit PR create.
- Host with port and sub-path; self-signed cert; HTTP-only instance.
- Concurrent `git fetch` + `git push` (credential helper + `keys.json` race).
- Installer: fresh install, upgrade, uninstall, PATH visible in a new terminal.

## 12. Release

Artifacts per release:

```
forgejo-cli-<ver>-windows-x86_64-setup.exe   # this fork
forgejo-cli-x86_64-windows.zip               # publish.yml; contains forgejo-cli.exe + fj.exe
forgejo-cli-x86_64-linux.tar.gz              # publish.yml; contains forgejo-cli + fj
forgejo-cli-aarch64-linux.tar.gz             # publish.yml; contains forgejo-cli + fj
SHA256SUMS                                   # setup + standalone binary
```

Build locally with `scripts\build.ps1`; it writes `dist\` and `dist\SHA256SUMS`.
Versioning: `version = "0.7.0+win.N"` in `Cargo.toml`; tag `v0.7.0+win.N`. Build
metadata keeps semver ordering intact for `update-check`, and the installer uses
only the part before `+`.

Pipelines:

- `.woodpecker/publish.yml` — Linux agents, on a tag. Builds the three archives
  and the container image. Uses `fj` from the container image to upload assets.
- `.woodpecker/windows-installer.yml` — Windows agent, tag or manual. Runs
  `scripts\build.ps1`, then `scripts\publish-windows.ps1` uploads the setup
  executable and `SHA256SUMS`. Requires `WOODPECKER_PLATFORM=windows/amd64`
  and Inno Setup 6 on the host.

Do not commit `target/`, `dist/`, `completions/`, installers, `keys.json`,
tokens, or certificates.

## 13. Upstream sync

- Remotes: `origin` = this fork, `upstream` = `https://codeberg.org/forgejo-contrib/forgejo-cli`.
- Track upstream tags (`v0.7.x`). Rebase the fork branch onto each upstream release; keep the diff small.
- Preserve `LICENSE-APACHE`, `LICENSE-MIT`, and add a short `NOTICE` describing the fork.
- Offer the auth commands upstream as a PR; keep the installer in this repo.

## 14. Current roadmap

- [x] Phase 0 — fork, rename bin to `forgejo-cli`, add `rust-toolchain.toml`, reproducible Windows build
- [x] Phase 1 — `auth setup-git`, `auth git-credential`, `auth status`, atomic `keys.json`, `add-token --force`
- [x] Phase 2 — Inno Setup installer, system PATH, completions, `WINDOWS.md`
- [x] Phase 3a — Woodpecker Windows installer job, `publish-windows.ps1`, `RELEASE.md`
- [x] Phase 3b — installer validated on the build host: fresh install and in-place upgrade
- [ ] Phase 3c — installer QA on a clean VM (no Rust/VS/git installed)
- [ ] Phase 3d — Authenticode signing of binary and setup executable
- [ ] Phase 3e — add `NOTICE`, push the fork, decide whether to upstream the auth commands

## 15. Definition of done (Phase 1)

- [x] `forgejo-cli auth add-token` stores a PAT.
- [x] `forgejo-cli auth setup-git` writes a working helper entry.
- [ ] Plain `git clone/push/pull` over HTTPS against a **real** instance (needs a live Forgejo and a PAT; not yet exercised).
- [x] `forgejo-cli auth status` explains the configuration without leaking secrets.
- [x] `cargo fmt --all --check` and `cargo clippy --all-targets -- -D warnings` pass. `typos` runs in CI only (not installed on the build host).

## 16. Implementation notes (hard-won)

Windows / PowerShell:

- PowerShell 5.1's `Set-Content -Encoding utf8` writes a BOM. Any file the tool reads (notably `keys.json`) must tolerate it; `strip_bom` does.
- `cargo ... 2>&1 | Tee-Object -FilePath log` makes PowerShell 5.1 wrap stderr as `NativeCommandError` and can truncate the log. Redirect with `> file 2>&1` or run without the pipeline. A non-zero `$LASTEXITCODE` right after a successful build here is that pipeline artifact, not a build failure.
- `Get-FileHash $a, $b` fails; use `Get-FileHash -Path $a, $b`.
- `$Host` is a read-only automatic variable; do not use it as a script variable (`$host_`).
- Write `SHA256SUMS` with `-Encoding ascii` so it has no BOM and `sha256sum -c` accepts it.
- A new terminal is required to see a PATH change; the current process keeps its old environment. To test without a new window, re-read `HKLM\...\Environment\Path` into `$env:PATH`.

Inno Setup:

- Pascal Script has no `Pointer` type, so `RegGetValueW` cannot be declared. Use `RegQueryStringValue` / `RegWriteExpandStringValue`.
- `RegQueryStringValue` expands `%VAR%` on read. Writing back with `RegWriteExpandStringValue` keeps the value `REG_EXPAND_SZ`; `RegWriteStringValue` would downgrade it to `REG_SZ`.
- `FileCopy` is deprecated in 6.7; use `CopyFile`.
- `VersionInfoVersion` needs four components: `0.7.0` fails, `0.7.0.0` works.
- `WizardImageFile` (164×314) and `WizardSmallImageFile` (55×55) accept PNG with an alpha channel; the modern wizard shows the transparent background correctly, so the same artwork works in light and dark mode.
- `SetupIconFile` also becomes the icon of the generated `unins000.exe` and the Add/Remove Programs entry uses `UninstallDisplayIcon`.
- Docs are embedded via `[Files]`, so rebuild the setup after editing them. Verify by comparing the installed file size to the source.
- Reinstalling over the same `AppId` is the upgrade test: PATH must still have exactly one entry and the uninstall list exactly one entry.

clap / Rust:

- The completion shell name is `power-shell`, not `powershell`.
- `#[clap(version)]` adds `--version`; the `version` subcommand still exists.
- `cargo build` with `[[bin]] name = "forgejo-cli"` produces no `fj` binary. The installer and release archives must add the alias.

Icons:

- `python icons/make-icons.py` regenerates `forgejo-cli.ico`, `forgejo-cli.png`, and the two wizard PNGs from `logo.svg`. It needs Pillow (`pip install pillow`) and Microsoft Edge, used as a headless SVG rasterizer. The generated files are committed; neither the build script nor CI runs Python.
- The `.ico` carries 16–256 px entries. Explorer picks the closest size, so keep the artwork legible at 16 px (the current glyph is).
- Resource versions map `0.7.0+win.3` to the four-part `0.7.0.3`; `numeric_version()` in `build.rs` does that conversion.

Verification commands:

```
fsutil hardlink list "C:\Program Files\Forgejo CLI\fj.exe"
(Get-Item 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').GetValueKind('Path')   # ExpandString
Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' | ...   # exactly one Forgejo entry
```
