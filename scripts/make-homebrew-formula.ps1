<#
.SYNOPSIS
  Generate Formula/agent-chat-aggregator.rb from dist/SHA256SUMS.txt.
#>
[CmdletBinding()]
param(
  [string]$SumsPath = "dist\SHA256SUMS.txt",
  [string]$OutPath = "dist\agent-chat-aggregator.rb",
  [string]$Tag = ""
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -Raw (Join-Path $repo "VERSION")).Trim()
if (-not $Tag) { $Tag = "v$version" }
$sumsFile = if ([System.IO.Path]::IsPathRooted($SumsPath)) { $SumsPath } else { Join-Path $repo $SumsPath }
$outFile = if ([System.IO.Path]::IsPathRooted($OutPath)) { $OutPath } else { Join-Path $repo $OutPath }

$hashes = @{}
if (Test-Path $sumsFile) {
  Get-Content $sumsFile | ForEach-Object {
    if ($_ -match '^([0-9a-fA-F]{64})\s+(.+)$') {
      $hashes[$matches[2].Trim()] = $matches[1].ToLower()
    }
  }
}

$armMac = if ($hashes["agent-chat-aggregator-macos-arm64.zip"]) { $hashes["agent-chat-aggregator-macos-arm64.zip"] } else { "REPLACE_WITH_SHA256" }
$x64Lin = if ($hashes["agent-chat-aggregator-linux-x64.zip"]) { $hashes["agent-chat-aggregator-linux-x64.zip"] } else { "REPLACE_WITH_SHA256" }

$formula = @"
class AgentChatAggregator < Formula
  desc "Master aggregate changelog and hierarchical topic timelines for AI agent work"
  homepage "https://docs.devcentr.org/tools/agent-chat-aggregator/"
  version "$version"
  license "MIT"

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/dev-centr/agent-chat-aggregator/releases/download/$Tag/agent-chat-aggregator-macos-arm64.zip"
      sha256 "$armMac"
    end
  end

  on_linux do
    if Hardware::CPU.intel?
      url "https://github.com/dev-centr/agent-chat-aggregator/releases/download/$Tag/agent-chat-aggregator-linux-x64.zip"
      sha256 "$x64Lin"
    end
  end

  def install
    bin.install "agent-chat-aggregator"
    prefix.install "LICENSE", "README.adoc" if File.exist?("README.adoc")
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/agent-chat-aggregator --version")
  end
end
"@
[System.IO.File]::WriteAllText($outFile, $formula + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Generated Homebrew formula at $outFile"
