#Requires -Version 5.1
# Internal helper for install.ps1. Use only engines built locally for this device.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SevenZip,
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$Config,
    [Parameter(Mandatory)][hashtable]$Archives,
    [string]$LocalEngines
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $Stage 'runtime-ai'
$rt = Join-Path $root 'runtime'
$vs = Join-Path $root 'Lib\site-packages'
$build = Join-Path $Stage 'build'
$trt = Join-Path $build 'vsmlrt-cuda'
$models = Join-Path $build 'models'
$target = Join-Path $Config 'runtime-ai'
if (Test-Path -LiteralPath $root) { throw 'A fresh staging directory is required.' }

function Expand-Component([string]$Source, [string]$Destination, [string[]]$Filters) {
    & $SevenZip x $Source "-o$Destination" -y @Filters | Out-Null
    if ($LASTEXITCODE) { throw "Failed to unpack $Source" }
}

# Use the wheel layout expected by VSScript's portable Python discovery.
Expand-Component $Archives['ai-python'] $root @()
Expand-Component $Archives['ai-vs'] $build @('wheel\*.whl')
$wheel = Get-ChildItem "$build\wheel" -Filter 'vapoursynth-79-*.whl' | Select-Object -First 1
Expand-Component $wheel.FullName $vs @('-tzip', '-xr!*.pdb', '-xr!plugins')
[IO.File]::WriteAllLines("$root\python314._pth", [string[]]@('python314.zip', '.', 'Lib/site-packages'))
Expand-Component $Archives['ai-trt'] $build @('vstrt.dll', 'vsmlrt-cuda\*.dll', 'vsmlrt-cuda\trtexec.exe', 'models\rife\rife_v4.6.onnx')
Expand-Component $Archives['ai-rife'] $models @('animejanai\rife\rife_v4.15_lite.onnx')
$span = 'mpv-upscale-2x_animejanai-v3.13.0\animejanai\onnx\2x_AnimeJaNai_HD_V3.1_Performance_SPANF3_b5f48_unshuffle_fp16.onnx'
Expand-Component $Archives['ai-span'] $models @($span)

$null = New-Item -ItemType Directory -Force -Path "$rt\vsmlrt-cuda"
Copy-Item -LiteralPath "$build\vstrt.dll" -Destination $rt
foreach ($dll in @('nvinfer_10.dll', 'nvinfer_plugin_10.dll', 'cudart64_13.dll',
        'vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll')) {
    Copy-Item -LiteralPath "$trt\$dll" -Destination "$rt\vsmlrt-cuda"
}
# ONNX weights, compiler, tactics cache and builder libraries stay in staging.
function New-LocalEngine([string]$Model, [string]$Name, [string]$Shape) {
    $out = Join-Path $rt "$Name.engine"
    if ($LocalEngines) {
        Copy-Item -LiteralPath (Join-Path $LocalEngines "$Name.engine") -Destination $out
    } else {
        Write-Host "Building $Name on your GPU. This may take several minutes."
        $argsTrt = @("--onnx=$Model", "--saveEngine=$out", "--shapes=input:$Shape",
            '--fp16', '--inputIOFormats=fp16:chw', '--outputIOFormats=fp16:chw',
            '--builderOptimizationLevel=2', '--memPoolSize=workspace:1400',
            "--timingCacheFile=$build\tactics.cache", '--skipInference')
        & "$trt\trtexec.exe" @argsTrt
        if ($LASTEXITCODE) { throw "TensorRT could not build $Name" }
    }
    if (!(Test-Path -LiteralPath $out -PathType Leaf) -or (Get-Item -LiteralPath $out).Length -lt 10000) {
        throw "Missing or incomplete engine: $Name"
    }
}

New-LocalEngine "$models\rife\rife_v4.6.onnx" 'rife-1920x1088' '1x11x1088x1920'
New-LocalEngine "$models\animejanai\rife\rife_v4.15_lite.onnx" 'rife_v4.15_lite-1280x736' '1x11x736x1280'
New-LocalEngine "$models\$span" 'performance-1280x720' '1x3x720x1280'

# Confirm the isolated runtime can load the filter before touching an existing install.
& "$root\python.exe" -B -c "import sys,vapoursynth as vs; vs.core.std.LoadPlugin(path=sys.argv[1]); print(vs.core.trt.Version()['version'])" "$rt\vstrt.dll"
if ($LASTEXITCODE) { throw 'VapourSynth / TensorRT runtime check failed.' }
if (!(Test-Path -LiteralPath "$vs\vapoursynth\vsscript.dll")) { throw 'Missing VSScript' }
if ((Test-Path -LiteralPath $target) -and ((Get-Item -LiteralPath $target).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Refusing to update a linked runtime folder.'
}
$null = New-Item -ItemType Directory -Force -Path $target
Get-ChildItem -LiteralPath $root -Force | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $target -Recurse -Force
}
Write-Host 'Local AI runtime is ready.'
