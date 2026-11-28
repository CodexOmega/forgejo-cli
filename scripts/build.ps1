# Build forgejo-cli.exe, its shell completions, and the Windows installer.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\build.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -SkipTests -NoInstaller
#
# Requires: rustup with the stable MSVC (or GNU) toolchain, and Inno Setup 6
# for the installer step.

param(
    [switch]$SkipTests,
    [switch]$NoInstaller
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root

try {
    $manifest = Get-Content Cargo.toml -Raw
    if ($manifest -notmatch '(?m)^version\s*=\s*"([^"]+)"') {
        throw "Could not read the package version from Cargo.toml"
    }
    $fullVersion = $Matches[1]
    $version = ($fullVersion -split '\+')[0]
    Write-Host "Building forgejo-cli $fullVersion"

    if (-not $SkipTests) {
        Write-Host "==> cargo test --release"
        cargo test --release
        if ($LASTEXITCODE -ne 0) { throw "Tests failed" }
    }

    Write-Host "==> cargo build --release"
    cargo build --release
    if ($LASTEXITCODE -ne 0) { throw "Build failed" }

    $exe = Join-Path $root "target\release\forgejo-cli.exe"
    if (-not (Test-Path $exe)) { throw "Missing $exe" }

    Write-Host "==> generating completions"
    $completions = Join-Path $root "completions"
    New-Item -ItemType Directory -Force $completions | Out-Null

    # The generator is spelled `power-shell` by clap.
    & $exe completion power-shell | Set-Content -Path (Join-Path $completions "forgejo-cli.ps1") -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw "completion power-shell failed" }
    & $exe completion bash | Set-Content -Path (Join-Path $completions "forgejo-cli.bash") -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw "completion bash failed" }

    foreach ($file in "forgejo-cli.ps1", "forgejo-cli.bash") {
        $path = Join-Path $completions $file
        if (-not (Test-Path $path) -or (Get-Item $path).Length -eq 0) {
            throw "Completion file $path is missing or empty"
        }
    }

    if ($NoInstaller) {
        Write-Host "Skipping installer (-NoInstaller)"
        return
    }

    $isccCandidates = @(
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe",
        (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe")
    )
    $iscc = $isccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) {
        throw "ISCC.exe not found. Install Inno Setup 6 or pass -NoInstaller."
    }

    Write-Host "==> compiling installer with $iscc"
    & $iscc "/DAppVersion=$version" "installer\installer.iss"
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed" }

    $setup = Join-Path $root "dist\forgejo-cli-$version-windows-x86_64-setup.exe"
    if (-not (Test-Path $setup)) { throw "Missing $setup" }

    Write-Host "==> checksums"
    $hashes = Get-FileHash -Path $exe, $setup -Algorithm SHA256
    $lines = $hashes | ForEach-Object {
        "{0}  {1}" -f $_.Hash.ToLowerInvariant(), (Split-Path $_.Path -Leaf)
    }
    $lines | Set-Content -Path (Join-Path $root "dist\SHA256SUMS") -Encoding ascii

    Write-Host ""
    Write-Host "Artifacts:"
    Write-Host "  $setup"
    Write-Host "  $exe"
    Write-Host "  $(Join-Path $root 'dist\SHA256SUMS')"
}
finally {
    Pop-Location
}
