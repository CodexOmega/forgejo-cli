# Forgejo CLI on Windows

`forgejo-cli` (also installed as `fj`) is a command-line client for Forgejo, in
the spirit of `gh`, `glab`, and `tea`. It handles the Forgejo-specific parts —
issues, pull requests, releases, organizations — and leaves day-to-day git
operations to `git` itself.

This fork adds the Windows pieces that upstream does not ship:

- an all-users installer with system PATH integration
- `forgejo-cli auth setup-git`, which wires the stored token into git so plain
  `git clone`, `git push`, and `git pull` work over HTTPS
- `forgejo-cli auth status`
- atomic writes to the token store

## Install

Run `forgejo-cli-<version>-windows-x86_64-setup.exe` and approve the UAC prompt.
The installer:

- installs to `C:\Program Files\Forgejo CLI`
- adds that directory to the **system** PATH (optional task, on by default)
- creates `fj.exe` as a hardlink to `forgejo-cli.exe`
- adds Start Menu entries and an uninstaller

Open a **new** terminal afterwards so the updated PATH is visible. Verify with:

```
forgejo-cli --version
```

Silent install (for deployment):

```
forgejo-cli-<version>-windows-x86_64-setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART
```

To skip the PATH change, add `/MERGETASKS="!addtopath"`.

## First-time setup

### 1. Create a token

On your Forgejo instance, open **Settings → Applications** and create an access
token with these scopes:

- `write:repository` — required for pushing and for repository operations
- `read:user` — used by `whoami` and other read-only commands

`auth status` reads only the local token store and git config; it makes no API
call.

### 2. Store the token

You do not need to be inside a repository; point the tool at your instance:

```
forgejo-cli -H https://git.example.com auth add-token
```

`-H` accepts a bare host or a full URL, including a port and a sub-path:

```
forgejo-cli -H https://git.example.com:3000/forgejo auth add-token
```

If you are already inside a clone, `forgejo-cli auth add-token` uses the remote's
host. If a token already exists for the host, add `--force` to replace it.

> `auth login` (the browser/OAuth flow) only works on instances that have a
> registered OAuth application. Self-hosted instances usually do not, so
> `auth add-token` is the reliable path.

### 3. Wire git to the token

From inside a repository, or with `-H`:

```
forgejo-cli auth setup-git
forgejo-cli -H https://git.example.com auth setup-git
```

This writes a credential helper to your global git config:

```
credential.https://git.example.com.helper = !"C:/Program Files/Forgejo CLI/forgejo-cli.exe" auth git-credential
```

After that, plain `git clone`, `git fetch`, `git push`, and `git pull` work over
HTTPS without prompting. Use `--local` to write to the current repository's
config instead of the global one, and `--unset` to remove the helper.

Check the result with:

```
forgejo-cli auth status
```

It prints each host, the auth method, and whether the git helper is configured.
It never prints the token.

## Everyday use

```
git clone https://git.example.com/owner/repo.git
cd repo

git add .
git commit -m "fix: handle empty config"
git push

forgejo-cli pr create
forgejo-cli pr list
forgejo-cli pr checkout 42
forgejo-cli issue list
```

Use `forgejo-cli --help` for the full command list.

## SSH instead of HTTPS

SSH push/pull already works through your normal SSH agent and keys:

```
forgejo-cli auth use-ssh
```

This only affects URLs that `forgejo-cli` itself generates (for example
`repo clone`). It does not configure the git credential helper.

## PowerShell completions

A completion script is installed to
`C:\Program Files\Forgejo CLI\completions\forgejo-cli.ps1`.

Load it for the current session:

```powershell
. "C:\Program Files\Forgejo CLI\completions\forgejo-cli.ps1"
```

To load it in every session, add that line to your profile:

```powershell
notepad $PROFILE
```

cmd.exe users can generate a completion file for their shell with
`forgejo-cli completion bash` inside Git Bash, or skip completions entirely.
(Note: the PowerShell generator is spelled `power-shell` on the command line.)

## Upgrading and uninstalling

To upgrade, run the newer setup executable. It reuses the same install directory,
replaces the binaries, and leaves your tokens and git config untouched. Close any
open terminal first, or the running `forgejo-cli.exe` may block the replace.

To uninstall, open **Settings → Apps → Installed apps → Forgejo CLI → Uninstall**,
or run:

```
"C:\Program Files\Forgejo CLI\unins000.exe" /VERYSILENT
```

The uninstaller removes the install directory, the `fj` alias, the Start Menu
entries, and the PATH entry it added. It deliberately keeps
`%APPDATA%\forgejo-cli` so a reinstall does not lose your logins; delete that
directory yourself if you want a clean slate.

## Where settings live

| What | Path |
|---|---|
| Tokens and aliases | `%APPDATA%\forgejo-cli\forgejo-cli\data\keys.json` |
| OAuth client IDs (optional) | `%APPDATA%\Cyborus\forgejo-cli\config\client_ids` |
| Installed binary | `C:\Program Files\Forgejo CLI\forgejo-cli.exe` |

`keys.json` is plain text. Treat it like an SSH private key: do not commit it,
do not share it, and keep your Windows account secure. Uninstalling keeps this
file so an upgrade or reinstall does not lose your logins; delete the directory
manually to remove it.

## Troubleshooting

**`forgejo-cli` is not recognized**

Open a new terminal. If it still fails, check that
`C:\Program Files\Forgejo CLI` is in PATH (`echo %PATH%` in cmd.exe). The
installer can skip the PATH task; rerun it or add the directory manually.

**git still asks for a password**

Run `forgejo-cli auth status` and confirm the helper is listed as configured for
the exact host, including the port and sub-path. Then check what git sees:

```
git config --get-all credential.https://git.example.com.helper
```

**Corporate proxy or self-signed certificate**

libgit2 on Windows uses the native HTTP stack. For a proxy, set `HTTPS_PROXY`
and `HTTP_PROXY`. For a private CA, point git at the bundle:

```
git config --global http.sslCAInfo C:\certs\corporate-ca.pem
```

**Long paths fail**

```
git config --global core.longpaths true
```

**A token was revoked**

```
forgejo-cli auth logout git.example.com
forgejo-cli -H https://git.example.com auth add-token
```

`auth logout` accepts the host with or without a trailing slash.
