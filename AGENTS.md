# AGENTS.md

Instructions for AI agents working in this repository.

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
| `src/completion.rs` | shell completions; defaults `bin_name` to `"fj"` at line 29 — must become `forgejo-cli` |
| `src/localization.rs` | Fluent bundle setup, locale selection, `ftl_*`/`h!`/`lh!` macros |
| `localization/en-US/messages.ftl` | canonical user-facing strings, embedded via `include_str!` |
| `localization/<lang>/messages.ftl` | translations, gated behind `locale.<lang>` Cargo features |
| `installer/installer.iss` | Inno Setup script (new) |
| `.woodpecker/` | upstream CI; keep it working (`publish.yml` builds the archives, `windows-installer.yml` builds the installer on a Windows agent) |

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

## 6. Upstream facts to preserve

These are current behaviors in upstream code. Read the code before changing any of them.

1. **Host keys are URL fragments, not bare hostnames.** `host_name()` in `src/main.rs` returns `url[BeforeHost..AfterPath]`, i.e. `host[:port][/subpath]`. On a sub-path install the key is `git.example.com:3000/forgejo`, not `git.example.com:3000`.
2. **Keys often carry a trailing slash.** URLs normalized to a directory (`https://host/`, `https://host/sub/`) yield keys like `host/` and `host/sub/`. `get_login()` does an exact `BTreeMap` lookup, so `auth logout` requires the exact string. New code must trim trailing `/` on both sides before comparing; consider a one-time key migration on load.
3. **The token store has two locations.** Current: `ProjectDirs::from("", "forgejo-cli", "forgejo-cli").data_dir()/keys.json` → `%APPDATA%\forgejo-cli\forgejo-cli\data\keys.json`. Legacy fallback: `ProjectDirs::from("", "Cyborus", "forgejo-cli").data_dir()/keys.json`, migrated on first load. Keep both paths working.
4. **`KeyInfo::save` truncates in place** and sets mode `0o600` on unix only. This is the concurrency bug this fork must fix.
5. **OAuth client IDs come from the legacy `Cyborus` config dir**, `.../Cyborus/forgejo-cli/config/client_ids`, plus `/etc/fj/client_ids` on unix, plus a built-in table (codeberg.org, code.forgejo.org, disroot, etc.). Self-hosted instances are absent, so `auth login` prints the applications URL instead.
6. **OAuth redirect is hard-coded** to `http://127.0.0.1:26218/` (client and listener).
7. **`auth add-token`, `auth login`, `auth use-ssh`, and `repo` commands resolve the host through `RepoInfo::get_current`.** That needs one of: a git repo with a usable remote, the global `-H/--host`, or `FJ_FALLBACK_HOST`. `forgejo-cli -H https://git.example.com auth add-token` must work from any directory.
8. **`auth add-token` refuses to overwrite an existing host** and prints "already exists". The fork should add `--force` rather than require `auth logout` first.
9. **Locale detection reads `LC_MESSAGES`/`LANG` only**, so Windows users always get `en-US`. Document this; add Windows locale detection only if asked.
10. **The Cargo package is named `forgejo-cli` and the binary target is `fj`.** `USER_AGENT` uses `CARGO_PKG_NAME`/`CARGO_PKG_VERSION`/`CARGO_PKG_REPOSITORY`, so the package name drives the HTTP user agent.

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

- `AppName=Forgejo CLI`, `DefaultDirName={autopf}\Forgejo CLI`, `PrivilegesRequired=admin`.
- Install: `forgejo-cli.exe`, `fj.exe` (hardlink/copy), `LICENSE-APACHE`, `LICENSE-MIT`, `WINDOWS.md`, `completions\forgejo-cli.ps1`.
- PATH: append `;{app}` only if absent, write back with `RegWriteExpandStringValue` so the value stays `REG_EXPAND_SZ`, and set `ChangesEnvironment=yes`. Inno's `RegQueryStringValue` expands variables on read; do not switch to `RegWriteStringValue`, which would silently turn PATH into `REG_SZ`.
- PowerShell completions: ship the generated script in `{app}\completions`. Do **not** edit `$PROFILE` from an all-users installer (it would only affect the installing account); document dot-sourcing in `WINDOWS.md`.
- Start Menu: docs, PowerShell here, uninstall.
- Silent: `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`.
- Uninstall: remove the exact PATH entry and the alias; keep `%APPDATA%\forgejo-cli` unless the user opts out.
- Sign binary and installer with `signtool` when a certificate is available.

## 11. Testing

Automated:

- `cargo fmt --all --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `typos`.
- Unit tests for: credential-protocol parsing, longest-host matching (port + sub-path + trailing slash), helper command quoting, atomic save.

Manual matrix:

- cmd.exe, Windows PowerShell 5.1, PowerShell 7.
- PAT, OAuth (where available), expired-token refresh, wrong token, no token.
- `clone`, commit, `push`, `pull`, force-push, `pr checkout`, AGit PR create.
- Host with port and sub-path; self-signed cert; HTTP-only instance.
- Concurrent `git fetch` + `git push` (credential helper + `keys.json` race).
- Installer: fresh install, upgrade, uninstall, PATH visible in a new terminal.

## 12. Release

Artifacts per release:

```
forgejo-cli-<ver>-windows-x86_64-setup.exe
forgejo-cli-<ver>-windows-x86_64.zip
SHA256SUMS
```

Versioning: `version = "0.7.0+win.N"` in `Cargo.toml`; tag `v0.7.0+win.N`. Build metadata keeps semver ordering intact for `update-check`.

Do not commit `target/`, installers, `keys.json`, tokens, or certificates.

## 13. Upstream sync

- Remotes: `origin` = this fork, `upstream` = `https://codeberg.org/forgejo-contrib/forgejo-cli`.
- Track upstream tags (`v0.7.x`). Rebase the fork branch onto each upstream release; keep the diff small.
- Preserve `LICENSE-APACHE`, `LICENSE-MIT`, and add a short `NOTICE` describing the fork.
- Offer the auth commands upstream as a PR; keep the installer in this repo.

## 14. Current roadmap

- [x] Phase 0 — fork, rename bin to `forgejo-cli`, add `rust-toolchain.toml`, reproducible Windows build
- [x] Phase 1 — `auth setup-git`, `auth git-credential`, `auth status`, atomic `keys.json`, `add-token --force`
- [x] Phase 2 — Inno Setup installer, system PATH, completions, `WINDOWS.md`
- [ ] Phase 3 — installer QA on a clean VM, code signing, release workflow

## 15. Definition of done (Phase 1)

- `forgejo-cli auth add-token` stores a PAT.
- `forgejo-cli auth setup-git` writes a working helper entry.
- Plain `git clone/push/pull` over HTTPS succeeds in cmd.exe and PowerShell with no prompt.
- `forgejo-cli auth status` explains the configuration without leaking secrets.
- `cargo fmt`, `clippy -D warnings`, and `cargo test` pass.
