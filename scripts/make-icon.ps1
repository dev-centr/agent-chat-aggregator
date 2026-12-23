<#
.SYNOPSIS
  Generate Windows .ico, .res, Tauri icons, and web favicons from the designed SVG marks.
#>
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$iconsDir = Join-Path $repo "assets\icons"
$tauriIcons = Join-Path $repo "desktop\src-tauri\icons"
$webPublic = Join-Path $repo "desktop\public"
$glyphSvg = Join-Path $iconsDir "agent-chat-aggregator-glyph.svg"
$markSvg = Join-Path $iconsDir "agent-chat-aggregator-mark.svg"

$inkscape = "C:\Program Files\Inkscape\bin\inkscape.com"
if (-not (Test-Path $inkscape)) { throw "Inkscape not found at $inkscape" }

$rcExe = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin" -Filter "rc.exe" -Recurse -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match 'x64\\rc\.exe$' } |
  Sort-Object FullName -Descending |
  Select-Object -First 1 -ExpandProperty FullName
if (-not $rcExe) { throw "Windows SDK x64 rc.exe not found" }

New-Item -ItemType Directory -Force $tauriIcons | Out-Null
New-Item -ItemType Directory -Force $webPublic | Out-Null

$scratch = Join-Path $env:LOCALAPPDATA "AgentWorkspace\temp\scratch\aca-icons"
New-Item -ItemType Directory -Force $scratch | Out-Null

function Render-Png([string]$svg, [int]$size, [string]$outPath) {
  & $inkscape --export-type=png --export-filename="$outPath" --export-width=$size --export-height=$size "$svg" | Out-Null
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $outPath)) { throw "Inkscape failed for $svg @ ${size}px" }
}

$sizes = @(16, 24, 32, 48, 64, 128, 180, 192, 256, 512)
$pngMap = @{}
foreach ($sz in $sizes) {
  $srcSvg = if ($sz -le 24) { $glyphSvg } else { $markSvg }
  $out = Join-Path $scratch "icon-$sz.png"
  Render-Png $srcSvg $sz $out
  $pngMap[$sz] = $out
}

# Build multi-frame app.ico (16, 24, 32, 48, 64, 128, 256)
$appIco = Join-Path $iconsDir "app.ico"
& magick $pngMap[16] $pngMap[24] $pngMap[32] $pngMap[48] $pngMap[64] $pngMap[128] $pngMap[256] $appIco
if ($LASTEXITCODE -ne 0) { throw "ImageMagick magick failed creating app.ico" }

# Copy Tauri icons
Copy-Item -Force $appIco (Join-Path $tauriIcons "icon.ico")
Copy-Item -Force $pngMap[32] (Join-Path $tauriIcons "32x32.png")
Copy-Item -Force $pngMap[128] (Join-Path $tauriIcons "128x128.png")
Copy-Item -Force $pngMap[256] (Join-Path $tauriIcons "128x128@2x.png")
Copy-Item -Force $pngMap[512] (Join-Path $tauriIcons "icon.png")

# Copy web favicons and PWA icons
Copy-Item -Force $appIco (Join-Path $webPublic "favicon.ico")
Copy-Item -Force $markSvg (Join-Path $webPublic "favicon.svg")
Copy-Item -Force $pngMap[180] (Join-Path $webPublic "apple-touch-icon.png")
Copy-Item -Force $pngMap[192] (Join-Path $webPublic "icon-192.png")
Copy-Item -Force $pngMap[512] (Join-Path $webPublic "icon-512.png")

# Write app.rc and compile app.res (for D exe embedding)
$rcPath = Join-Path $iconsDir "app.rc"
$resPath = Join-Path $iconsDir "app.res"
[System.IO.File]::WriteAllText($rcPath, "1 ICON `"app.ico`"`n", (New-Object System.Text.UTF8Encoding($false)))
& $rcExe /nologo /fo "$resPath" "$rcPath"
if ($LASTEXITCODE -ne 0) { throw "rc.exe failed compiling app.res" }

# Write manifest.webmanifest
$manifest = @'
{
  "name": "Agent Chat Aggregator",
  "short_name": "Agent Changelog",
  "start_url": "/",
  "display": "standalone",
  "background_color": "#181d27",
  "theme_color": "#2f6f6d",
  "icons": [
    { "src": "/icon-192.png", "sizes": "192x192", "type": "image/png" },
    { "src": "/icon-512.png", "sizes": "512x512", "type": "image/png" },
    { "src": "/favicon.svg", "sizes": "any", "type": "image/svg+xml" }
  ]
}
'@
[System.IO.File]::WriteAllText((Join-Path $webPublic "manifest.webmanifest"), $manifest, (New-Object System.Text.UTF8Encoding($false)))

Write-Host "Icons generated and compiled cleanly: $appIco, $resPath"
