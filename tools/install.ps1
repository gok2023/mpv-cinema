#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$SevenZip = "$env:ProgramFiles\7-Zip\7z.exe",
    [switch]$WithAI
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$cache = Join-Path $root '.work'
$config = Join-Path $root 'portable_config'
$binary = Join-Path $root 'mpv.exe'
$shaders = Join-Path $config 'shaders'
if (!(Test-Path -LiteralPath $SevenZip -PathType Leaf)) { throw '7-Zip required. Supply -SevenZip with the full path to 7z.exe.' }
if (Get-Process mpv -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $binary }) { throw 'Close this mpv instance first.' }
if (!(Test-Path -LiteralPath (Join-Path $config 'mpv.conf'))) { throw 'Checkout incomplete.' }
$null = New-Item -ItemType Directory -Force -Path $cache, $shaders, (Join-Path $config 'screenshots')
$assets = Get-Content (Join-Path $PSScriptRoot 'sources.json') -Raw | ConvertFrom-Json
if (!$WithAI) { $assets = $assets | Where-Object { $_.type -notlike 'ai-*' } }
function Get-AssetPath($asset) {
    Join-Path $cache ('get-' + [IO.Path]::GetFileName(([uri]$asset.url).AbsolutePath))
}
function Test-AssetHash($path, $expected) {
    (Test-Path -LiteralPath $path -PathType Leaf) -and ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $expected)
}
# Verify every pinned dependency before touching the installed player.
foreach ($asset in $assets) {
    $file = Get-AssetPath $asset
    if (!(Test-AssetHash $file $asset.sha256)) {
        Write-Host "Downloading $($asset.url)"
        Invoke-WebRequest -UseBasicParsing -Uri $asset.url -OutFile "$file.part" -TimeoutSec 600
        if (!(Test-AssetHash "$file.part" $asset.sha256)) { throw "SHA-256 mismatch: $file" }
        Move-Item -LiteralPath "$file.part" -Destination $file -Force
    }
    Write-Host "Verified $(Split-Path $file -Leaf)"
}
$stage = Join-Path $cache ('stage-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $stage
try {
    foreach ($asset in $assets) {
        $file = Get-AssetPath $asset
        switch ($asset.type) {
            'core' {
                & $SevenZip x $file "-o$stage\core" -y mpv.exe mpv.com d3dcompiler_43.dll mpv\fonts.conf | Out-Null
                if ($LASTEXITCODE) { throw 'Failed to extract mpv' }
            }
            'ui' { Expand-Archive -LiteralPath $file -DestinationPath "$stage\ui" }
            'anime' { Expand-Archive -LiteralPath $file -DestinationPath "$stage\anime" }
        }
    }
    foreach ($file in @('mpv.exe','mpv.com','d3dcompiler_43.dll','mpv\fonts.conf')) {
        if (!(Test-Path -LiteralPath "$stage\core\$file")) { throw "Missing core component: $file" }
    }
    foreach ($file in @('scripts\uosc\main.lua','scripts\uosc\bin\ziggy-windows.exe','fonts\uosc_icons.otf')) {
        if (!(Test-Path -LiteralPath "$stage\ui\$file")) { throw "Missing UI component: $file" }
    }
    # Copy only components managed by this installer. Preserve local config and data.
    $null = New-Item -ItemType Directory -Force -Path "$root\mpv", "$config\fonts"
    Copy-Item -LiteralPath "$stage\core\mpv\fonts.conf" -Destination "$root\mpv" -Force
    foreach ($file in @('mpv.exe','mpv.com','d3dcompiler_43.dll')) {
        Copy-Item -LiteralPath "$stage\core\$file" -Destination $root -Force
    }
    Copy-Item -Path "$stage\ui\fonts\*" -Destination "$config\fonts" -Force
    Copy-Item -LiteralPath "$stage\ui\scripts\uosc" -Destination "$config\scripts" -Recurse -Exclude 'ziggy-linux','ziggy-darwin' -Force
    foreach ($file in @(
        'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl',
        'Anime4K_Restore_CNN_Soft_M.glsl', 'Anime4K_Restore_CNN_Soft_VL.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Upscale_CNN_x2_L.glsl',
        'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_Upscale_CNN_x2_UL.glsl'
    )) {
        Copy-Item -LiteralPath "$stage\anime\$file" -Destination $shaders -Force
    }
    foreach ($asset in $assets) {
        $file = Get-AssetPath $asset
        if ($asset.type -eq 'preview') { Copy-Item -LiteralPath $file -Destination "$config\scripts\thumbfast.lua" -Force }
        if ($asset.type -eq 'shader') {
            Copy-Item -LiteralPath $file -Destination (Join-Path $shaders ([IO.Path]::GetFileName(([uri]$asset.url).AbsolutePath))) -Force
        }
    }
    if ($WithAI) {
        $archives = @{}
        foreach ($asset in $assets) {
            if ($asset.type -like 'ai-*') { $archives[$asset.type] = Get-AssetPath $asset }
        }
        & "$PSScriptRoot\prepare-ai.ps1" -SevenZip $SevenZip -Stage $stage -Config $config -Archives $archives
    }
    Write-Host "Ready: $binary"
} finally {
    $resolved = (Resolve-Path -LiteralPath $stage).Path
    if ((Split-Path -Parent $resolved) -eq $cache -and (Split-Path -Leaf $resolved) -match '^stage-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
