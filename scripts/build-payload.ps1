<#
.SYNOPSIS
  Build D release engine, SolidJS v2 web bundle, and Tauri v2 release exe,
  then stage dist/payload/ for Ibex packaging.
#>
[CmdletBinding()]
param(
  [switch]$SkipEngine,
  [switch]$SkipFrontend,
  [switch]$SkipTauri
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$payload = Join-Path $repo "dist\payload"

$env:CI = "true"
if (-not $SkipEngine) {
  Push-Location $repo
  try {
    & dub build --compiler=ldc2 --build=release --config=application
    if ($LASTEXITCODE -ne 0) { throw "dub release build failed" }
  } finally { Pop-Location }
}

if (-not $SkipTauri) {
  Push-Location (Join-Path $repo "desktop")
  try {
    $env:ACA_BUILD_ID = (Get-Date).ToUniversalTime().ToString("yyyyMMdd-HHmm")
    $env:ACA_COMMIT_SHA = (& git -C $repo rev-parse --short HEAD 2>$null)
    if ($SkipFrontend) {
      $tauriCfg = '{"build":{"beforeBuildCommand":""}}'
      & pnpm exec tauri build --no-bundle --config $tauriCfg
    } else {
      & pnpm exec tauri build --no-bundle
    }
    if ($LASTEXITCODE -ne 0) { throw "tauri build --no-bundle failed" }
  } finally { Pop-Location }
} elseif (-not $SkipFrontend) {
  Push-Location $repo
  try {
    & pnpm --filter agent-chat-aggregator-desktop build
    if ($LASTEXITCODE -ne 0) { throw "frontend build failed" }
  } finally { Pop-Location }
}

Remove-Item -Recurse -Force $payload -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force (Join-Path $payload "engine") | Out-Null
New-Item -ItemType Directory -Force (Join-Path $payload "web") | Out-Null

$cargoTarget = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $repo "desktop\src-tauri\target" }
$tauriExe = Join-Path $cargoTarget "release\agent-chat-aggregator-desktop.exe"
$engineExe = Join-Path $repo "agent-chat-aggregator.exe"
$webDist = Join-Path $repo "desktop\dist"

if (-not (Test-Path $tauriExe)) { throw "Missing Tauri exe: $tauriExe" }
if (-not (Test-Path $engineExe)) { throw "Missing engine exe: $engineExe" }

$exeAscii = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($tauriExe))
if (-not $exeAscii.Contains("/assets/index-")) {
  throw "Tauri release exe does not contain embedded frontend assets (/assets/index-); custom-protocol bundling did not run."
}

Copy-Item -Force $tauriExe (Join-Path $payload "AgentChatAggregator.exe")
Copy-Item -Force $engineExe (Join-Path $payload "engine\agent-chat-aggregator.exe")
Copy-Item -Recurse -Force (Join-Path $webDist "*") (Join-Path $payload "web")
Copy-Item -Force (Join-Path $repo "assets\icons\app.ico") (Join-Path $payload "app.ico")
Copy-Item -Force (Join-Path $repo "LICENSE") (Join-Path $payload "LICENSE")
Copy-Item -Force (Join-Path $repo "VERSION") (Join-Path $payload "VERSION")

Write-Host "Staged payload at $payload"
