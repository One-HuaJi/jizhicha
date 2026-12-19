#requires -Version 5.1
<#
.SYNOPSIS
    Validate and package a Flutter Windows x64 Release directory.
    For public builds use jizhicha/tool/build_release_sanitized.ps1 so the
    resulting archive is also scanned for local build paths.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseDir,
    [Parameter(Mandatory)][string]$OutFile,
    [string]$Version
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$root = Split-Path -Parent $PSScriptRoot
$release = (Resolve-Path -LiteralPath $ReleaseDir).ProviderPath.TrimEnd('\')
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
if ([IO.Path]::GetExtension($output) -ine '.zip') { throw 'OutFile must be a .zip file.' }
if (-not $Version) {
    $line = Select-String -LiteralPath (Join-Path $root 'jizhicha\pubspec.yaml') -Pattern '^version:\s*(\S+)'
    $Version = $line.Matches[0].Groups[1].Value
}
$actual = (Get-Item -LiteralPath (Join-Path $release 'jizhicha.exe')).VersionInfo.FileVersion
if ($Version -notmatch '^\d+\.\d+\.\d+(\+\d+)?$' -or
    ($actual -ne $Version -and $actual.Split('+')[0] -ne $Version)) {
    throw "Expected Windows version $Version, found $actual."
}

function Assert-Amd64Binary([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Invalid DOS header in $(Split-Path $Path -Leaf)." }
        $reader.BaseStream.Position = 0x3c
        $reader.BaseStream.Position = $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) {
            throw "Expected an x64 PE binary for $(Split-Path $Path -Leaf)."
        }
    } finally { $reader.Dispose() }
}

$required = @(
    'jizhicha.exe', 'flutter_windows.dll', 'huse_vpn_ffi.dll', 'wintun.dll',
    'flutter_onnxruntime_plugin.dll', 'onnxruntime.dll', 'gal_plugin.dll',
    'flutter_secure_storage_windows_plugin.dll', 'url_launcher_windows_plugin.dll',
    'msvcp140.dll', 'msvcp140_1.dll', 'vcruntime140.dll', 'vcruntime140_1.dll',
    'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin',
    'data/flutter_assets/NOTICES.Z', 'data/flutter_assets/assets/models/ddddocr_common_old.onnx',
    'data/flutter_assets/assets/templates/zongce_form_template.docx',
    'licenses/wintun/LICENSE.txt', 'licenses/wintun-bindings/LICENSE',
    'licenses/onnxruntime/LICENSE', 'licenses/onnxruntime/ThirdPartyNotices.txt'
)
foreach ($name in $required) {
    $path = Join-Path $release $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -eq 0) {
        throw "Missing or empty Windows release file: $name"
    }
}
if (Test-Path -LiteralPath (Join-Path $release 'data/flutter_assets/kernel_blob.bin')) {
    throw 'Refusing to package a debug Flutter build.'
}

# Exclude symbols, logs and build intermediates. Include additional plugin and
# redistributable DLLs provided by CMake, along with all declared Flutter assets.
$files = Get-ChildItem -LiteralPath $release -File | Where-Object {
    $_.Name -in 'jizhicha.exe', 'native_assets.json' -or $_.Extension -eq '.dll'
}
$files += Get-ChildItem -LiteralPath (Join-Path $release 'data'), (Join-Path $release 'licenses') -File -Recurse
$entries = [ordered]@{ 'LICENSE' = Join-Path $root 'LICENSE' }
foreach ($file in $files) {
    if ($file.Extension -in '.dll', '.exe') { Assert-Amd64Binary $file.FullName }
    $name = $file.FullName.Substring($release.Length + 1).Replace('\', '/')
    $entries[$name] = $file.FullName
}

[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output)) | Out-Null
$tempFile = "$output.$([Guid]::NewGuid().ToString('N')).tmp"
try {
    $zip = [IO.Compression.ZipFile]::Open($tempFile, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entry in $entries.GetEnumerator()) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $entry.Value, $entry.Key) | Out-Null
        }
    } finally { $zip.Dispose() }
    Move-Item -LiteralPath $tempFile -Destination $output -Force
} finally {
    if (Test-Path -LiteralPath $tempFile) { Remove-Item -LiteralPath $tempFile -Force }
}
Write-Host "Windows x64 package verified: $actual ($($entries.Count) files)"
exit 0
