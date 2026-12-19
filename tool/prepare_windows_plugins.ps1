#requires -Version 5.1
<#
.SYNOPSIS
    Populate Flutter's plugin links in a Windows build workspace without
    Developer Mode. Run only after pub has resolved the locked dependencies.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProjectDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$project = (Resolve-Path -LiteralPath $ProjectDir).ProviderPath
$manifest = Get-Content -LiteralPath (Join-Path $project '.flutter-plugins-dependencies') -Raw -Encoding UTF8 |
    ConvertFrom-Json
# Flutter enumerates both desktop projects when enabled, even for an APK build.
foreach ($platform in 'windows', 'linux') {
    if (-not (Test-Path -LiteralPath (Join-Path $project $platform) -PathType Container)) { continue }
    $links = Join-Path $project "$platform\flutter\ephemeral\.plugin_symlinks"
    [IO.Directory]::CreateDirectory($links) | Out-Null
    foreach ($plugin in $manifest.plugins.$platform) {
        if ($plugin.name -notmatch '^[a-zA-Z0-9_]+$') { throw 'Invalid Flutter plugin name.' }
        $link = Join-Path $links $plugin.name
        $target = (Resolve-Path -LiteralPath $plugin.path).ProviderPath
        if (-not (Test-Path -LiteralPath (Join-Path $target 'pubspec.yaml') -PathType Leaf)) {
            throw "Missing package for $($plugin.name)."
        }
        if (Test-Path -LiteralPath $link) {
            $item = Get-Item -LiteralPath $link -Force
            if (-not $item.LinkType -or
                [IO.Path]::GetFullPath(@($item.Target)[0]).TrimEnd('\') -ine $target.TrimEnd('\')) {
                throw "Unexpected plugin link for $($plugin.name). Use a clean build directory."
            }
            continue
        }
        New-Item -ItemType Junction -Path $link -Target $target | Out-Null
    }
}
