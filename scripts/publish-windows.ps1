# Upload the Windows installer and checksums to the release for the current tag.
#
# Used by .woodpecker/windows-installer.yml. Expects the Woodpecker environment
# variables CI_FORGE_URL, CI_REPO_URL, CI_COMMIT_TAG and the TOKEN secret.

param(
    [string]$Exe = (Join-Path (Split-Path -Parent $PSScriptRoot) "target\release\forgejo-cli.exe"),
    [string]$Dist = (Join-Path (Split-Path -Parent $PSScriptRoot) "dist")
)

$ErrorActionPreference = "Stop"

foreach ($pair in @(
        @{ Name = "CI_FORGE_URL"; Value = $env:CI_FORGE_URL },
        @{ Name = "CI_REPO_URL"; Value = $env:CI_REPO_URL },
        @{ Name = "CI_COMMIT_TAG"; Value = $env:CI_COMMIT_TAG },
        @{ Name = "TOKEN"; Value = $env:TOKEN }
    )) {
    if ([string]::IsNullOrWhiteSpace($pair.Value)) {
        throw "Missing environment variable $($pair.Name)"
    }
}

if (-not (Test-Path $Exe)) { throw "Missing $Exe" }

$assets = @()
$sums = Join-Path $Dist "SHA256SUMS"
if (Test-Path $sums) { $assets += $sums }
$assets += Get-ChildItem $Dist -Filter "*-setup.exe" -File | ForEach-Object { $_.FullName }
if ($assets.Count -eq 0) { throw "Nothing to upload in $Dist" }

$host_ = $env:CI_FORGE_URL -replace '^https?://', ''

& $Exe --host $env:CI_FORGE_URL auth add-token --force $env:TOKEN
if ($LASTEXITCODE -ne 0) { throw "auth add-token failed" }

try {
    foreach ($asset in $assets) {
        Write-Host "uploading $(Split-Path $asset -Leaf)"
        & $Exe release --repo $env:CI_REPO_URL asset create $env:CI_COMMIT_TAG $asset
        if ($LASTEXITCODE -ne 0) { throw "upload failed: $asset" }
    }
}
finally {
    & $Exe auth logout $host_
}
