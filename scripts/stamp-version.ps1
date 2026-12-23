<#
.SYNOPSIS
  Validate that VERSION matches packaging/installer.kdl, packaging/contract.kdl, Cargo.toml, tauri.conf.json, and package.json.
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -Raw (Join-Path $repo "VERSION")).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+') { throw "Invalid VERSION: $version" }

$checks = @(
  @{ path = "packaging\installer.kdl"; pattern = "version `"$version`"" },
  @{ path = "packaging\contract.kdl"; pattern = "version `"$version`"" },
  @{ path = "desktop\package.json"; pattern = "`"version`": `"$version`"" },
  @{ path = "desktop\src-tauri\tauri.conf.json"; pattern = "`"version`": `"$version`"" },
  @{ path = "desktop\src-tauri\Cargo.toml"; pattern = "version = `"$version`"" }
)

foreach ($c in $checks) {
  $full = Join-Path $repo $c.path
  $raw = Get-Content -Raw $full
  if (-not $raw.Contains($c.pattern)) {
    throw "Version mismatch in $($c.path): expected $($c.pattern)"
  }
}
Write-Host "Version $version matches across all manifests."
