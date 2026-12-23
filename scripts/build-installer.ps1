<#
.SYNOPSIS
  Build the Windows installer with Ibex from dist/payload/.
#>
[CmdletBinding()]
param(
  [ValidateSet("nsis", "portable-zip")][string]$Plugin = "nsis",
  [switch]$SkipPayload,
  [switch]$SkipEngine,
  [switch]$SkipFrontend,
  [switch]$SkipTauri
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$payload = Join-Path $repo "dist\payload"

if (-not $SkipPayload) {
  $pargs = @{}
  if ($SkipEngine) { $pargs.SkipEngine = $true }
  if ($SkipFrontend) { $pargs.SkipFrontend = $true }
  if ($SkipTauri) { $pargs.SkipTauri = $true }
  & (Join-Path $PSScriptRoot "build-payload.ps1") @pargs
}

if (-not (Test-Path (Join-Path $payload "AgentChatAggregator.exe"))) {
  throw "No staged payload at $payload"
}

Copy-Item -Force (Join-Path $repo "packaging\installer.kdl") $payload
Copy-Item -Force (Join-Path $repo "packaging\contract.kdl") $payload
Remove-Item -Recurse -Force (Join-Path $payload "dist") -ErrorAction SilentlyContinue

& ibex build $payload --plugin=$Plugin
if ($LASTEXITCODE -ne 0) { throw "ibex build failed" }

$out = Join-Path $payload "dist"
Get-ChildItem $out -File | Where-Object { $_.Name -like "*setup*.exe" -or $_.Extension -eq ".zip" } | ForEach-Object {
  Copy-Item -Force $_.FullName (Join-Path $repo "dist\$($_.Name)")
  Write-Host "Built dist\$($_.Name)"
}
