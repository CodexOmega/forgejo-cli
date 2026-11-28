# End-to-end smoke test for the auth additions.
#
# Uses a temporary keys.json (backing up any real one) and a temporary global
# git config, so it does not touch your real credentials or git settings.
#
#   powershell -ExecutionPolicy Bypass -File scripts\smoke-test.ps1

param(
    [string]$Exe = (Join-Path (Split-Path -Parent $PSScriptRoot) "target\release\forgejo-cli.exe")
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $Exe)) { throw "Missing $Exe" }

$keysDir = Join-Path $env:APPDATA "forgejo-cli\forgejo-cli\data"
$keysPath = Join-Path $keysDir "keys.json"
$backup = $null
if (Test-Path $keysPath) {
    $backup = Get-Content $keysPath -Raw
}

$configPath = Join-Path $env:TEMP ("fj-smoke-gitconfig-" + [guid]::NewGuid().ToString("N"))
$failures = 0

function Check([bool]$condition, [string]$message) {
    if ($condition) {
        Write-Host "ok   $message"
    } else {
        Write-Host "FAIL $message"
        $script:failures++
    }
}

try {
    New-Item -ItemType Directory -Force $keysDir | Out-Null
    @'
{
  "hosts": {
    "git.example.com/": {
      "type": "Application",
      "token": "test-token"
    },
    "git.example.com:3000/forgejo/": {
      "type": "Application",
      "token": "subpath-token"
    }
  },
  "aliases": {},
  "default_ssh": []
}
'@ | Set-Content -Path $keysPath -Encoding ascii

    Write-Host "== credential helper =="
    $request = "protocol=https`nhost=git.example.com`npath=owner/repo.git`n`n"
    $out = ($request | & $Exe auth git-credential get) -join "`n"
    Check ($out -match "username=forgejo-cli") "returns a username"
    Check ($out -match "password=test-token") "returns the stored token"
    Check (($out -split "`n" | Where-Object { $_ -and $_ -notmatch '^(username|password)=' }).Count -eq 0) "prints only protocol lines"

    $request = "protocol=https`nhost=git.example.com:3000`npath=forgejo/owner/repo.git`n`n"
    $out = ($request | & $Exe auth git-credential get) -join "`n"
    Check ($out -match "password=subpath-token") "matches host:port/subpath"

    $request = "protocol=https`nhost=unknown.example.com`npath=owner/repo.git`n`n"
    $out = ($request | & $Exe auth git-credential get) -join "`n"
    Check ($out -eq "") "prints nothing for an unknown host"

    $request = "protocol=ssh`nhost=git.example.com`n`n"
    $out = ($request | & $Exe auth git-credential get) -join "`n"
    Check ($out -eq "") "ignores non-HTTP protocols"

    Write-Host "== auth status =="
    $status = (& $Exe auth status) -join "`n"
    Check ($status -match "git\.example\.com") "lists the host"
    Check ($status -notmatch "test-token") "does not leak the token"

    Write-Host "== auth setup-git =="
    $env:GIT_CONFIG_GLOBAL = $configPath
    & $Exe -H https://git.example.com auth setup-git | Out-Null
    $helper = (& git config --global --get-all "credential.https://git.example.com.helper") -join "`n"
    Check ($helper -match 'auth git-credential') "writes the helper"
    Check ($helper -match 'forgejo-cli\.exe') "points at the current executable"

    & $Exe -H https://git.example.com auth setup-git | Out-Null
    $count = (& git config --global --get-all "credential.https://git.example.com.helper").Count
    Check ($count -eq 1) "is idempotent"

    & $Exe -H https://git.example.com auth setup-git --unset | Out-Null
    & git config --global --get-all "credential.https://git.example.com.helper" 2>$null | Out-Null
    Check ($LASTEXITCODE -ne 0) "removes the helper"

    Write-Host "== auth list =="
    $list = (& $Exe auth list) -join "`n"
    Check ($list -match "git\.example\.com") "lists stored hosts"
}
finally {
    Remove-Item Env:\GIT_CONFIG_GLOBAL -ErrorAction SilentlyContinue
    Remove-Item $configPath -Force -ErrorAction SilentlyContinue

    if ($null -ne $backup) {
        Set-Content -Path $keysPath -Value $backup -NoNewline -Encoding utf8
    } else {
        Remove-Item $keysPath -Force -ErrorAction SilentlyContinue
    }
}

if ($failures -gt 0) {
    Write-Host "$failures check(s) failed"
    exit 1
}

Write-Host "all checks passed"
