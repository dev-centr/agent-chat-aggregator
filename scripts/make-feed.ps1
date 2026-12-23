<#
.SYNOPSIS
  Emit canonical latest.json (devcentr.update-feed/v1) and SHA256SUMS.txt.
#>
[CmdletBinding()]
param(
  [string]$OutDir = "dist",
  [string]$Tag = ""
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -Raw (Join-Path $repo "VERSION")).Trim()
if (-not $Tag) { $Tag = "v$version" }
$dir = if ([System.IO.Path]::IsPathRooted($OutDir)) { $OutDir } else { Join-Path $repo $OutDir }

$artifacts = Get-ChildItem $dir -File | Where-Object {
  $_.Name -like "*setup*.exe" -or $_.Extension -in @(".zip", ".tar.gz", ".gz")
} | Sort-Object Name

$sumsLines = @()
$assetsObj = [ordered]@{}
foreach ($a in $artifacts) {
  $hash = (Get-FileHash -Algorithm SHA256 $a.FullName).Hash.ToLower()
  $sumsLines += "$hash  $($a.Name)"
  $assetsObj[$a.Name] = [ordered]@{
    url = "https://github.com/dev-centr/agent-chat-aggregator/releases/download/$Tag/$($a.Name)"
    sha256 = $hash
    size = $a.Length
  }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllLines((Join-Path $dir "SHA256SUMS.txt"), $sumsLines, $utf8NoBom)

$feed = [ordered]@{
  schema = "devcentr.update-feed/v1"
  appId = "agent-chat-aggregator"
  version = $version
  tag = $Tag
  publishedAt = (Get-Date).ToUniversalTime().ToString("o")
  releaseNotesUrl = "https://github.com/dev-centr/agent-chat-aggregator/releases/tag/$Tag"
  assets = $assetsObj
} | ConvertTo-Json -Depth 6

[System.IO.File]::WriteAllText((Join-Path $dir "latest.json"), $feed + "`n", $utf8NoBom)
Write-Host "Wrote latest.json and SHA256SUMS.txt in $dir"
