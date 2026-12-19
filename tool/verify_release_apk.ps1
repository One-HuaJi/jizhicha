<#
.SYNOPSIS
校验一个 release APK 的包名、versionCode/versionName、ABI 与签名证书。

.DESCRIPTION
发布前手工核对六项（versionCode、ABI、签名、SHA……）时，最容易出错的是
「以为验过了，其实验的是上一个包」。这个脚本把能从 APK 里直接读出来的事实
全部读出来并和期望值比对，任何一项不符就非零退出，供 CI 或本地门禁调用。

.EXAMPLE
pwsh tool/verify_release_apk.ps1 -Apk release/official/v1.1.1/jizhicha-1.1.1-arm64-v8a.apk -ExpectedVersionName 1.1.1 -ExpectedVersionCode 13001

.EXAMPLE
pwsh tool/verify_release_apk.ps1 -Apk app-release.apk -ExpectedVersionName 1.1.2 -ExpectedVersionCode 15000 -ExpectedAbi x86_64
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Apk,
    [Parameter(Mandatory = $true)][string]$ExpectedVersionName,
    [Parameter(Mandatory = $true)][int]$ExpectedVersionCode,
    [string]$ExpectedPackage = 'com.one.huaji',
    [ValidateSet('arm64-v8a', 'x86_64')][string]$ExpectedAbi = 'arm64-v8a',
    # 期望的签名证书 SHA-256（大写十六进制，不带冒号）。留空则只要求「已签名且校验通过」。
    [string]$ExpectedCertSha256 = '',
    [string]$AndroidSdk = '',
    [switch]$RequireCompressedNativeLibs
)

$ErrorActionPreference = 'Stop'

function Fail([string]$message) {
    Write-Host "FAIL: $message" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path -LiteralPath $Apk)) { Fail "APK 不存在：$Apk" }
$Apk = (Resolve-Path -LiteralPath $Apk).Path

if ([string]::IsNullOrWhiteSpace($AndroidSdk)) {
    $AndroidSdk = $env:ANDROID_SDK_ROOT
    if ([string]::IsNullOrWhiteSpace($AndroidSdk)) { $AndroidSdk = $env:ANDROID_HOME }
}
if ([string]::IsNullOrWhiteSpace($AndroidSdk)) { Fail '找不到 Android SDK：请设置 ANDROID_SDK_ROOT / ANDROID_HOME。' }

$buildToolsRoot = Join-Path $AndroidSdk 'build-tools'
if (-not (Test-Path -LiteralPath $buildToolsRoot)) { Fail "SDK 里没有 build-tools：$buildToolsRoot" }

# 取版本号最大的 build-tools（目录名形如 36.0.0）。
$buildTools = Get-ChildItem -LiteralPath $buildToolsRoot -Directory |
    Where-Object { $_.Name -match '^\d+(\.\d+)*$' } |
    Sort-Object { [version]($_.Name) } -Descending |
    Where-Object { (Test-Path (Join-Path $_.FullName 'aapt2.exe')) -or (Test-Path (Join-Path $_.FullName 'aapt2')) } |
    Select-Object -First 1
if (-not $buildTools) { Fail "build-tools 里找不到 aapt2：$buildToolsRoot" }

$aapt2 = Join-Path $buildTools.FullName 'aapt2.exe'
if (-not (Test-Path -LiteralPath $aapt2)) { $aapt2 = Join-Path $buildTools.FullName 'aapt2' }
$apksigner = Join-Path $buildTools.FullName 'apksigner.bat'
if (-not (Test-Path -LiteralPath $apksigner)) { $apksigner = Join-Path $buildTools.FullName 'apksigner' }

Write-Host "build-tools: $($buildTools.Name)"

# ---- 1) badging：包名 / versionCode / versionName / ABI ----
$badging = & $aapt2 dump badging $Apk 2>&1
if ($LASTEXITCODE -ne 0) { Fail "aapt2 dump badging 失败：$badging" }
$packageLine = $badging | Where-Object { $_ -like 'package:*' } | Select-Object -First 1
if (-not $packageLine) { Fail 'badging 输出里没有 package 行' }

$packageName = if ($packageLine -match "name='([^']+)'") { $Matches[1] } else { '' }
$versionCode = if ($packageLine -match "versionCode='(\d+)'") { [int]$Matches[1] } else { -1 }
$versionName = if ($packageLine -match "versionName='([^']*)'") { $Matches[1] } else { '' }

$nativeLine = $badging | Where-Object { $_ -like 'native-code:*' } | Select-Object -First 1
$nativeCode = @([regex]::Matches([string]$nativeLine, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })

Write-Host "package      : $packageName"
Write-Host "versionName  : $versionName"
Write-Host "versionCode  : $versionCode"
Write-Host "native-code  : $($nativeCode -join ', ')"

if ($packageName -ne $ExpectedPackage) { Fail "包名不符：期望 $ExpectedPackage，实际 $packageName" }
if ($versionName -ne $ExpectedVersionName) { Fail "versionName 不符：期望 $ExpectedVersionName，实际 $versionName" }
if ($versionCode -ne $ExpectedVersionCode) { Fail "versionCode 不符：期望 $ExpectedVersionCode，实际 $versionCode" }

if ($nativeCode.Count -ne 1 -or $nativeCode[0] -cne $ExpectedAbi) {
    Fail "ABI 不符：期望 $ExpectedAbi，实际 $($nativeCode -join ', ')"
}

if ($RequireCompressedNativeLibs) {
    $manifest = & $aapt2 dump xmltree $Apk --file AndroidManifest.xml 2>&1
    if ($LASTEXITCODE -ne 0 -or -not ($manifest -match 'android:extractNativeLibs(?:\(0x[0-9a-f]+\))?=true\s*$')) {
        Fail 'GitHub APK 未声明安装时解压原生库'
    }
}

# ---- 2) aapt2 只列目录，继续核对会在运行时加载的每个原生库及 ELF 架构。----
$requiredLibraries = @(
    'libapp.so', 'libflutter.so', 'libdartjni.so', 'libhuse_vpn_mobile_ffi.so',
    'libonnxruntime.so', 'libonnxruntime4j_jni.so'
)
$expectedMachine = if ($ExpectedAbi -eq 'x86_64') { 62 } else { 183 } # EM_X86_64 / EM_AARCH64
$archive = [System.IO.Compression.ZipFile]::OpenRead($Apk)
try {
    foreach ($library in $requiredLibraries) {
        $entry = $archive.GetEntry("lib/$ExpectedAbi/$library")
        if ($null -eq $entry) { Fail "APK 缺少 $ExpectedAbi 原生库：$library" }
        if ($RequireCompressedNativeLibs -and $entry.CompressedLength -ge $entry.Length) {
            Fail "GitHub APK 原生库未压缩：$library"
        }
        $reader = [System.IO.BinaryReader]::new($entry.Open())
        try {
            $header = $reader.ReadBytes(20)
        } finally {
            $reader.Dispose()
        }
        # ELF64、小端，e_machine 位于偏移 18 处。
        if ($header.Length -ne 20 -or [BitConverter]::ToString($header, 0, 6) -ne '7F-45-4C-46-02-01' -or
            $header[18] -ne $expectedMachine -or $header[19] -ne 0) {
            Fail "原生库不是有效的 $ExpectedAbi ELF64 文件：$library"
        }
    }
} finally {
    $archive.Dispose()
}
Write-Host "native libs  : $ExpectedAbi ($($requiredLibraries.Count) checked)"

# ---- 3) apksigner：必须已签名且校验通过 ----
$verifyOutput = & $apksigner verify --verbose --print-certs $Apk 2>&1
if ($LASTEXITCODE -ne 0) { Fail "apksigner verify 失败：$verifyOutput" }
$certLine = $verifyOutput | Where-Object { $_ -match 'certificate SHA-256 digest:' } | Select-Object -First 1
if (-not $certLine) { Fail 'apksigner 输出里没有证书 SHA-256' }
# 只取 digest 标签之后的部分，同时接受连续十六进制和冒号分隔的指纹。
$certSha256 = ($certLine -split 'certificate SHA-256 digest:', 2)[1].Trim().Replace(':','').ToUpperInvariant()
if ($certSha256 -notmatch '^[0-9A-F]{64}$') { Fail "无法解析签名证书 SHA-256：$certLine" }
Write-Host "signer SHA256: $certSha256"

if (-not [string]::IsNullOrWhiteSpace($ExpectedCertSha256)) {
    $expected = $ExpectedCertSha256.Replace(':','').ToUpperInvariant()
    if ($expected -notmatch '^[0-9A-F]{64}$') { Fail 'ExpectedCertSha256 必须是 64 位十六进制指纹。' }
    if ($certSha256 -ne $expected) { Fail "签名证书不符：期望 $expected，实际 $certSha256" }
}

Write-Host 'OK: APK 元数据与签名校验通过。' -ForegroundColor Green
