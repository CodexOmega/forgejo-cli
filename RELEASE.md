# Building and releasing

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Rust | stable, 1.85+ | `rustup target` not needed for the default MSVC host |
| Visual Studio Build Tools | 2022+ | C++ workload, for linking and `libgit2` |
| Inno Setup | 6.3+ | `ISCC.exe`; only needed for the installer |
| git | 2.34+ | used by `auth setup-git` and `auth status` |

MSYS2 with `mingw-w64-x86_64-gcc` is only needed if you build the
`x86_64-pc-windows-gnu` target instead of the MSVC one.

## One command

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1
```

This runs, in order:

1. `cargo test --release`
2. `cargo build --release`
3. generates `completions\forgejo-cli.ps1` and `completions\forgejo-cli.bash`
4. compiles `installer\installer.iss` with Inno Setup
5. writes `dist\SHA256SUMS`

Useful flags:

```powershell
# skip tests for a quick local package
.\scripts\build.ps1 -SkipTests

# just the binary and completions
.\scripts\build.ps1 -NoInstaller
```

## Artifacts

```
dist\forgejo-cli-<version>-windows-x86_64-setup.exe
dist\SHA256SUMS
target\release\forgejo-cli.exe
```

The installer embeds the binary and the PowerShell completion script. The
release archives from `publish.yml` contain both `forgejo-cli` and the `fj`
alias.

## Icons

`icons\logo.svg` is the source artwork. `icons\make-icons.py` rasterizes it with
headless Edge and writes `forgejo-cli.ico`, `forgejo-cli.png`,
`wizard-large.png`, and `wizard-small.png`; the generated files are committed so
the build and CI need neither Python nor Pillow:

```powershell
python -m pip install pillow
python icons\make-icons.py
```

`build.rs` embeds `icons\forgejo-cli.ico` (plus version info) into
`forgejo-cli.exe` through `winresource`, and `installer\installer.iss` uses the
same `.ico` for the setup executable and the two PNGs for the wizard. Rebuild
the installer after changing any of them.

## Smoke test

`scripts\smoke-test.ps1` exercises the auth additions without touching your
real credentials: it backs up `keys.json`, writes a temporary one, points git at
a temporary global config via `GIT_CONFIG_GLOBAL`, and restores everything
afterwards.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\smoke-test.ps1
```

It covers:

- git credential protocol output (`get`, unknown host, non-HTTP protocol)
- host matching with a port and a sub-path
- `auth status` never printing the token
- `auth setup-git` add, idempotency, and `--unset`

## Versioning

`Cargo.toml` carries `version = "0.7.0+win.N"`. The `+win.N` build metadata is
valid semver, ignored by `update-check`, and keeps ordering intact. The
installer uses the part before `+`.

Tag releases as `v0.7.0+win.N` to match.

## CI

This fork uses the existing Woodpecker setup in `.woodpecker/`:

| File | Runs on | Produces |
|---|---|---|
| `publish.yml` | Linux agents, on a tag | `.zip` and `.tar.gz` archives, container image |
| `windows-installer.yml` | Windows agent, on a tag or manual | setup `.exe` + `SHA256SUMS`, uploaded to the release |

Both pipelines name the binary `forgejo-cli` and ship `fj` as an alias, matching
the installer.

`windows-installer.yml` needs an agent registered with
`WOODPECKER_PLATFORM=windows/amd64` and Inno Setup 6 installed. Steps run
directly on that host (Woodpecker's local backend ignores `image:` on Windows),
so Rust, Visual Studio Build Tools, git, and `ISCC.exe` must be on `PATH`.
It authenticates with the `token` secret and uploads via
`forgejo-cli release ... asset create`.

To publish the installer from a workstation instead, run `scripts\build.ps1`
and attach `dist\forgejo-cli-*-setup.exe` to the release by hand.

## Signing

If you have an Authenticode certificate:

```powershell
signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 `
  target\release\forgejo-cli.exe
```

Sign the binary **before** compiling the installer, then sign the installer
itself. Unsigned builds still work, but SmartScreen will warn on first run.

## Manual install test

1. Run `dist\forgejo-cli-<version>-windows-x86_64-setup.exe`.
2. Approve UAC.
3. Open a **new** cmd.exe or PowerShell window.
4. `forgejo-cli --version` and `fj --version`.
5. `forgejo-cli -H https://your.instance auth add-token`
6. `forgejo-cli -H https://your.instance auth setup-git`
7. Clone and push over HTTPS without a password prompt.

To remove it, use **Settings → Apps → Forgejo CLI**, or
`"C:\Program Files\Forgejo CLI\unins000.exe" /VERYSILENT`.
`%APPDATA%\forgejo-cli` is intentionally left behind.
