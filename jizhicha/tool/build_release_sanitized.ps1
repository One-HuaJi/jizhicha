#requires -Version 7.0
<#
.SYNOPSIS
    脱敏发布构建：把仓库复制到一个**中性路径**再构建，构建完自动跑发布前断言门，
    门失败就删掉产物并非 0 退出。

.DESCRIPTION
    为什么必须"先复制到脱敏目录再构建"
    ----------------------------------
    Dart AOT 快照（Android 的 `lib/<abi>/libapp.so`、Windows 的 `data/app.so`）会把
    **构建时的工作目录绝对路径**编进去。在真实工作区里直接 `flutter build`，
    `<工作区根>/...`、`<系统用户目录>/...` 这类路径就随产物一起公开分发；
    改成从中性目录（如 `C:\build\jizhicha-<ver>-sanitize\jizhicha`）构建，
    编进去的就是中性路径，问题自然消失。这是 v1.0.2/v1.0.3 用过、
    v1.0.4 起被丢弃、需要恢复的做法。

    每次在独立工作目录构建一个目标，检查源码、平台依赖及成品中的路径。
    Android 使用环境变量提供的正式签名。Windows 不需要 Android SDK 或签名凭据。

.PARAMETER Target
    android-arm64（默认）、android-x64、windows-x64，或 all（全部构建并生成校验清单）。

.PARAMETER Version
    版本号，用于拼接脱敏目录名与产物名，例如 `1.1.0+13000` 或 `1.1.0`。
    省略时自动读 `pubspec.yaml` 的 `version:`。

.PARAMETER SanitizeRoot
    脱敏工作区根目录，默认 `C:\build`。实际构建目录为
    `<SanitizeRoot>\jizhicha-<version>-<target>-sanitize\jizhicha`。

.PARAMETER OutDir
    可选：门通过后把 APK 或 Windows ZIP 复制到该目录。

.PARAMETER ForGitHub
    为 GitHub Releases 构建由 Android 安装时解压原生库的 APK，Windows 包不变。

.PARAMETER Force
    工作区有未提交改动时继续（默认只告警并要求本开关）。
    ⚠️ 构建会调用 cargo（`android/app/build.gradle.kts` 的 buildRustAndroid*），
       `huse-vpn-next/` 下的未完成改动会被编进原生库，导致"半改状态"产物。

.PARAMETER SkipBuild
    配合 -NoCopy 校验同版本的已有构建，不执行 flutter build。Windows 会重新打包。

.PARAMETER NoCopy
    跳过第 4 步的复制（复用已存在的脱敏目录）。用于在已复制好的目录上做流程验证；
    ⚠️ 日常发布**不要**用它 —— 不重新复制就无法保证产物是在中性目录里构建的。

.PARAMETER KeepWorkDir
    构建结束后保留脱敏目录（默认保留，便于排查；传 -KeepWorkDir:$false 可删）。

.EXAMPLE
    .\tool\build_release_sanitized.ps1 -Target android-x64 -OutDir ..\dist
#>
[CmdletBinding()]
param(
    [ValidateSet('android-arm64', 'android-x64', 'windows-x64', 'all')]
    [string]$Target = 'android-arm64',
    [string]$Version,
    [string]$SanitizeRoot = 'C:\build',
    [string]$OutDir,
    [switch]$Force,
    [switch]$SkipBuild,
    [switch]$NoCopy,
    [bool]$KeepWorkDir = $true,
    [switch]$ForGitHub,
    [switch]$TeachingDiagnostics
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)      # .../jizhicha
$isDesktop = $Target -eq 'windows-x64'
if ($TeachingDiagnostics -and ($ForGitHub -or $Target -notin 'android-arm64', 'android-x64' -or $SkipBuild)) {
    throw '教学评价诊断仅用于单独构建的 Android 内测包'
}
$releaseTools = Join-Path (Split-Path -Parent $RepoRoot) 'tool'
$script:ToolDir = Join-Path $RepoRoot 'tool'
$script:GateScript = Join-Path $ToolDir 'check_release_artifacts.ps1'

# 复制时要排除的目录（相对仓库根，脚本会展开成绝对路径）。
#   * 密钥/内部资料：`.git`（含全部历史，绝不能带出去）、`release`（未公开归档 + 密钥）、
#     `docs\internal`、`android\app\release`、`.idea`
#   * 重新生成的构建产物（不带过去纯粹是省时间省空间，都会在脱敏目录里重建）：
#     `build`、`.dart_tool`、`huse-vpn-next\target`（本机实测 ~19 GB 的 cargo 中间产物）、
#     `windows\flutter\ephemeral`（含 .plugin_symlinks，正是 Windows 包路径泄漏的来源）、
#     `android\.gradle`、`android\build`
# ⚠️ robocopy 的 /XD、/XF 是拿**绝对路径**与通配模式比对的：传相对路径不会命中，
#    所以下面统一展开成绝对路径（`release` 当初"看起来生效"只是巧合 —— 绝对路径里恰好含 release）。
$ExcludeDirNames = @(
    '.git', '.idea', 'build', '.dart_tool', 'release', 'docs\internal', 'android\app\release',
    'huse-vpn-next\target', 'windows\flutter\ephemeral', 'linux\flutter\ephemeral',
    'android\.gradle', 'android\build', 'android\app\src\main\jniLibs', '.dsh', 'android\.kotlin'
)
if (-not $isDesktop) { $ExcludeDirNames += 'windows', 'linux' }
$privateDirs = @('screen', 'jizhicha_offline', 'zongce_proofs')
$privateFiles = @(
    'jizhicha_schedule_*', 'jizhicha_settings.json', 'jizhicha_privacy.enabled',
    'jizhicha_campus_keep_alive.json', 'widget_schedule.json', 'widget_settings.json',
    'zongce_form.json', 'fitness_latest_result.json', '综测加减分自评表*.docx',
    'schedule_background.jpg', 'schedule_background.jpeg', 'schedule_background.png',
    'schedule_background.webp', 'schedule_background.bmp', 'schedule_background.gif'
)
$ExcludeFilePatterns = @('*.env', '.env', '.env.*', '*.pem', '*.key', '.flutter-plugins-dependencies', '*.log', 'local.properties', 'HANDOFF*.md', '*.jks', '*.keystore', '*.p12', '*.pfx', 'key.properties', '*.apk', '*.zip', '*.aab', '*.iml')

function Get-SafePathLabel {
    param([string]$p)
    # 日志里不打印真实工作区路径/账户名
    # 工作区根按 RepoRoot 反推（3 层父目录），脚本里不写死任何本机路径字面量。
    $wsRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $RepoRoot))
    if ($wsRoot) { $p = $p -replace [regex]::Escape($wsRoot), '<workspace-root>' }
    return ($p -replace '(?i)([A-Z]:[\\/]+Users[\\/]+)[^\\/]+', '${1}***')
}

function Write-Step { param([string]$m) Write-Host ""; Write-Host "== $m" -ForegroundColor Cyan }
function Write-Warn { param([string]$m) Write-Host "[WARN] $m" -ForegroundColor Yellow }
function Write-Err { param([string]$m) Write-Host "[ERROR] $m" -ForegroundColor Red }

# ---------------------------------------------------------------------------
# 0. 前置检查
# ---------------------------------------------------------------------------
Write-Step '0. 前置检查'

if ($SkipBuild -and -not $NoCopy) { Write-Err '-SkipBuild 必须与 -NoCopy 同用，以保留已有构建'; exit 2 }
if (-not $KeepWorkDir -and -not $OutDir) { Write-Err '清理工作目录前需要指定 -OutDir'; exit 2 }

if (-not (Test-Path -LiteralPath $GateScript)) {
    Write-Err '找不到 check_release_artifacts.ps1'
    exit 2
}

if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot 'pubspec.yaml'))) {
    Write-Err "此处不是 jizhicha 仓库（缺 pubspec.yaml）: $(Get-SafePathLabel $RepoRoot)"
    exit 2
}

# 文件名、实际版本与检查所用的版本必须相同。
$verLine = Select-String -LiteralPath (Join-Path $RepoRoot 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$'
if (-not $verLine) { Write-Err 'pubspec.yaml 需要 version: X.Y.Z+N'; exit 2 }
$versionName = $verLine.Matches[0].Groups[1].Value
$versionCode = $verLine.Matches[0].Groups[2].Value
if ($Version -and $Version -notin @($versionName, "$versionName+$versionCode")) {
    Write-Err '-Version 与 pubspec.yaml 不一致'; exit 2
}
$Version = "$versionName+$versionCode"
if (-not (Select-String -LiteralPath (Join-Path $RepoRoot 'lib\update_check.dart') -SimpleMatch "currentAppVersion = '$versionName'")) {
    Write-Err 'update_check.dart 与 pubspec.yaml 版本不一致'; exit 2
}
# 分开构建，避免 Flutter 将两个 ABI 写入同名 app-release.apk。
# 只在三份成品均验证通过后为这一版本生成清单，忽略目录内其他历史文件。
$packages = [ordered]@{
    'android-arm64' = 'arm64-v8a.apk'
    'android-x64' = 'x86_64.apk'
    'windows-x64' = 'Windows-x64.zip'  # v1.0.9 的桌面更新器区分大小写
}
if ($Target -eq 'all') {
    if (-not $OutDir) { Write-Err '构建全部平台时请用 -OutDir 指定输出目录'; exit 2 }
    $options = @{} + $PSBoundParameters
    $options.Version = $Version
    $files = foreach ($platform in $packages.Keys) {
        $options.Target = $platform
        & $PSCommandPath @options | Out-Host
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        Get-Item -LiteralPath (Join-Path $OutDir "jizhicha-v$versionName-$($packages[$platform])")
    }
    foreach ($algorithm in 'SHA256', 'SHA1') {
        $sums = foreach ($file in $files) {
            $hash = Get-FileHash -LiteralPath $file.FullName -Algorithm $algorithm
            '{0}  {1}' -f $hash.Hash.ToLowerInvariant(), $file.Name
        }
        $sums | Set-Content -LiteralPath (Join-Path $OutDir "$($algorithm)SUMS") -Encoding ascii
    }
    Write-Host '全部构建和校验通过，已生成 SHA256SUMS 和 SHA1SUMS。'
    exit 0
}
$SanitizeRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SanitizeRoot)
$workRoot = Join-Path $SanitizeRoot "jizhicha-$($versionName)_$versionCode-$Target-sanitize"
$src = Join-Path $workRoot 'jizhicha'

# 磁盘空间：Android release 构建（含 cargo 重编原生库）需要数 GB 余量
try {
    $driveLetter = (Split-Path -Qualifier $SanitizeRoot).TrimEnd(':')
    $freeGB = [math]::Round((Get-PSDrive -Name $driveLetter).Free / 1GB, 1)
    if ($freeGB -lt 3) { Write-Err ("脱敏根所在盘可用空间仅 {0} GB，不足以完成构建" -f $freeGB); exit 2 }
    Write-Host ("脱敏根所在盘可用空间: {0} GB" -f $freeGB)
}
catch { Write-Warn '无法读取磁盘可用空间，跳过该项检查' }

Write-Host ("仓库根      : {0}" -f (Get-SafePathLabel $RepoRoot))
Write-Host ("版本        : {0}" -f $Version)
Write-Host ("脱敏构建目录: {0}" -f $workRoot)

# ---------------------------------------------------------------------------
# 0.5 源码隐私门禁（按字段形态扫描已跟踪文件）
# ---------------------------------------------------------------------------
Write-Step '0.5 源码隐私门禁（按字段形态扫描已跟踪文件）'
$piiScript = Join-Path $ToolDir 'check_pii.ps1'
if (Test-Path -LiteralPath $piiScript) {
    # 用独立进程跑：门禁脚本里有大量脚本级变量，跟构建脚本同会话跑会互相污染
    # （实测在构建脚本里调用会报 "找不到属性 Count"）。
    $pwshExe = (Get-Process -Id $PID).Path
    & $pwshExe -NoProfile -File $piiScript -RepoRoot $RepoRoot -NoValueInOutput
    if ($LASTEXITCODE -ne 0) { Write-Err '源码隐私门禁未通过，已中止构建。'; exit 1 }
} else {
    Write-Err '未找到 tool/check_pii.ps1，无法检查源码'; exit 2
}

# ---------------------------------------------------------------------------
# 1. 签名凭据：从 User 级环境变量提升到当前进程（已启动的 shell 不会回溯继承）
# ---------------------------------------------------------------------------
$keys = @('JIZHICHA_KEYSTORE_FILE', 'JIZHICHA_KEY_ALIAS', 'JIZHICHA_STORE_PASSWORD', 'JIZHICHA_KEY_PASSWORD')
if (-not $isDesktop) {
    if ([int]$versionCode -le 14900) { Write-Err 'versionCode 必须高于 v1.0.9 x86_64 的 14900'; exit 2 }
    Write-Step '1. 检查 Android 签名凭据'
    foreach ($n in $keys) {
        if (-not [Environment]::GetEnvironmentVariable($n)) {
            $v = [Environment]::GetEnvironmentVariable($n, 'User')
            if (-not $v) { Write-Err "缺少签名环境变量 $n"; exit 2 }
            Set-Item -Path "env:$n" -Value $v
        }
    }
    if (-not (Test-Path -LiteralPath $env:JIZHICHA_KEYSTORE_FILE -PathType Leaf)) {
        Write-Err 'JIZHICHA_KEYSTORE_FILE 指向的文件不存在'; exit 2
    }
    $env:ALLOW_DEBUG_SIGNING = 'false'
    $studioJdk = 'C:\Program Files\Android\Android Studio\jbr'
    if (Test-Path -LiteralPath $studioJdk) { $env:JAVA_HOME = $studioJdk }
    if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = $env:ANDROID_SDK_ROOT }
    if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
    if (-not (Test-Path -LiteralPath $env:ANDROID_HOME)) { Write-Err '未找到 Android SDK'; exit 2 }
    $env:GRADLE_USER_HOME = Join-Path $SanitizeRoot 'gradle-home-sanitize'
    New-Item -ItemType Directory -Force -Path $env:GRADLE_USER_HOME | Out-Null
}

Write-Step '2. 工具链环境'
if (-not $env:PUB_CACHE) {
    # 优先复用现有的中性缓存，避免从用户目录编译插件。
    $parent = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $RepoRoot))
    $cache = if ($parent) { Join-Path $parent 'jizhicha-pub-cache' }
    $env:PUB_CACHE = if ($cache -and (Test-Path -LiteralPath $cache)) { $cache } else { Join-Path $SanitizeRoot 'pub-cache' }
}

$flutter = (Get-Command flutter -ErrorAction SilentlyContinue)
if (-not $flutter) { Write-Err 'PATH 里找不到 flutter'; exit 2 }
$cargo = (Get-Command cargo -ErrorAction SilentlyContinue)
if (-not $cargo) { Write-Warn 'PATH 里找不到 cargo —— 若构建需要重编 Rust 原生库会失败' }

Write-Host ("  PUB_CACHE = {0}" -f (Get-SafePathLabel $env:PUB_CACHE))

# ---------------------------------------------------------------------------
# 3. 未提交改动检查（**只读**，不做任何 git 写操作）
# ---------------------------------------------------------------------------
Write-Step '3. 未提交改动检查（只读 git status）'

$dirty = @()
try {
    $st = & git -C $RepoRoot status --porcelain 2>$null
    if ($LASTEXITCODE -eq 0 -and $st) { $dirty = @($st) }
}
catch { Write-Warn 'git status 调用失败，跳过该项检查' }

$rustDirty = @($dirty | Where-Object { $_ -match 'huse-vpn-next' })
if ($dirty.Count -gt 0) {
    Write-Warn ("工作区有 {0} 处未提交改动" -f $dirty.Count)
    # 本机调试文档或截图的文件名也可能含姓名，构建日志只输出改动数量。
    if ($rustDirty.Count -gt 0) {
        Write-Warn ("其中 {0} 处落在 huse-vpn-next/ —— 构建会调用 cargo 重编原生库，未完成的 Rust 改动会被编进产物" -f $rustDirty.Count)
    }
    else {
        Write-Warn '构建会调用 cargo 重编 Rust 原生库，未提交改动都会进入产物'
    }
    if (-not $Force) {
        Write-Err '拒绝在未提交改动上构建。确认无碍后加 -Force 重跑。'
        exit 3
    }
    Write-Warn '-Force 已指定，继续；请自行确认上述改动的可发布性。'
}
else {
    Write-Host '  工作区干净'
}

# ---------------------------------------------------------------------------
# 4. 复制到中性路径（排除密钥与内部资料）
# ---------------------------------------------------------------------------
Write-Step '4. 复制仓库到脱敏目录'

if ($NoCopy) {
    if (-not (Test-Path -LiteralPath (Join-Path $src 'pubspec.yaml'))) {
        Write-Err ("-NoCopy 但脱敏目录不存在或不完整: {0}" -f (Get-SafePathLabel $src))
        exit 4
    }
    Write-Warn '-NoCopy：复用已存在的脱敏目录，跳过了重新复制与排除项校验（仅用于流程验证）'
}
else {

    if (Test-Path -LiteralPath $src) {
        $resolved = (Resolve-Path -LiteralPath $src).ProviderPath
        if ($resolved -ne $src -or (Get-Item -LiteralPath $src).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
            (Get-Item -LiteralPath $workRoot).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
            Write-Err ("拒绝删除不在 SanitizeRoot 下的目录: {0}" -f (Get-SafePathLabel $resolved))
            exit 2
        }
        Write-Host ("  清理已存在的脱敏目录: {0}" -f (Get-SafePathLabel $src))
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $workRoot | Out-Null

    $robocopyArgs = @($RepoRoot, $src, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/XJ', '/R:1', '/W:1')
    $robocopyArgs += '/XD'
    foreach ($d in $ExcludeDirNames) { $robocopyArgs += (Join-Path $RepoRoot $d) }
    # 按目录名排除任意层级的离线账号目录、证明照片和导出目录。
    $robocopyArgs += $privateDirs
    $robocopyArgs += '/XF'
    $robocopyArgs += $ExcludeFilePatterns
    $robocopyArgs += $privateFiles
    & robocopy @robocopyArgs | Out-Null
    $rc = $LASTEXITCODE
    if ($rc -ge 8) { Write-Err ("robocopy 失败，退出码 {0}" -f $rc); exit 4 }
    Write-Host ("  robocopy 完成（退出码 {0}）" -f $rc)

    if (-not (Test-Path -LiteralPath (Join-Path $src 'pubspec.yaml'))) { Write-Err '复制结果不完整（缺 pubspec.yaml）'; exit 4 }

    # 排除项校验：这些目录/文件在脱敏目录里**必须不存在**（robocopy 的 /XD、/XF 是绝对路径匹配，
    # 配错了会静默漏拷 —— 比如 19 GB 的 cargo target 目录）
    foreach ($d in $ExcludeDirNames) {
        $p = Join-Path $src $d
        if (Test-Path -LiteralPath $p) {
            Write-Err ("排除失败：脱敏目录里仍有 {0}，请检查 robocopy 参数" -f $d)
            exit 4
        }
    }
}

# 复用目录时也要验证，发现疑似个人资料只报错，不打印路径或删除文件。
$privateHit = Get-ChildItem -LiteralPath $src -Recurse -Force -ErrorAction Stop |
    Where-Object { $_.Name -in $privateDirs -or $_.Name -in $privateFiles -or
        $_.Name -like 'jizhicha_schedule_*' -or $_.Name -like '综测加减分自评表*.docx' } |
    Select-Object -First 1
if ($null -ne $privateHit) {
    Write-Err '脱敏构建目录含个人缓存或导出文件，已中止。请使用新的脱敏目录。'
    exit 5
}

# 脱敏目录里**绝不能**有签名密钥文件
$keyHits = Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.jks', '.keystore', '.p12', '.pfx' -or $_.Name -eq 'key.properties' -or $_.Name -like 'HANDOFF*.md' }
$keyHits = @($keyHits)
if ($keyHits.Count -gt 0) {
    Write-Err ("脱敏目录里仍有不该出现的文件 {0} 个，已中止并清理:" -f $keyHits.Count)
    foreach ($k in $keyHits) {
        Write-Err ("    {0}" -f (Get-SafePathLabel $k.FullName))
        Remove-Item -LiteralPath $k.FullName -Force -ErrorAction SilentlyContinue
    }
    exit 5
}
Write-Host ("  脱敏目录已校验：无 *.jks/*.keystore/*.p12/*.pfx/key.properties/HANDOFF.md")
Write-Host ("  脱敏目录: {0}" -f (Get-SafePathLabel $src))

# ---------------------------------------------------------------------------
# 5. 各平台只交付通过验证的独立文件。
# ---------------------------------------------------------------------------
$abi = if ($Target -eq 'android-x64') { 'x86_64' } else { 'arm64-v8a' }
$outName = "jizhicha-v$versionName-$($packages[$Target])"
$artifact = if ($isDesktop) {
    Join-Path $src "build\$outName"
} else {
    Join-Path $src 'build\app\outputs\flutter-apk\app-release.apk'
}
if (-not $SkipBuild) {
    Write-Step "5. 构建 $Target"
    Push-Location $src
    try {
        & flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0 -and $isDesktop -and (Test-Path -LiteralPath '.flutter-plugins-dependencies')) {
            # Windows 未开启开发者模式时，Flutter 可能无法创建插件符号链接。
            & (Join-Path $releaseTools 'prepare_windows_plugins.ps1') -ProjectDir $src
            & flutter pub get --enforce-lockfile
        }
        if ($LASTEXITCODE -ne 0) { Write-Err 'flutter pub get 失败'; exit 7 }

        if ($isDesktop) {
            & flutter build windows --release --no-pub
            if ($LASTEXITCODE -ne 0) { Write-Err 'Windows 构建失败'; exit 7 }
        } else {
            $oldCompact = $env:ORG_GRADLE_PROJECT_jizhichaGithubApk
            try {
                if ($ForGitHub) { $env:ORG_GRADLE_PROJECT_jizhichaGithubApk = 'true' }
                $extraArgs = @()
                if ($TeachingDiagnostics) {
                    $extraArgs += '--dart-define=JIZHICHA_EVALUATION_LOG=true'
                    $extraArgs += "--dart-define=JIZHICHA_EVALUATION_BUILD=$Version"
                }
                & flutter build apk --release --no-pub --target-platform $Target @extraArgs
                if ($LASTEXITCODE -ne 0) { Write-Err 'APK 构建失败'; exit 7 }
            } finally {
                $env:ORG_GRADLE_PROJECT_jizhichaGithubApk = $oldCompact
            }
        }
    }
    finally { Pop-Location }
}

if ($isDesktop) {
    & (Join-Path $releaseTools 'package_windows.ps1') -ReleaseDir (Join-Path $src 'build\windows\x64\runner\Release') -OutFile $artifact -Version $Version
    if ($LASTEXITCODE -ne 0) { Write-Err 'Windows 打包失败'; exit 7 }
}
if (-not (Test-Path -LiteralPath $artifact -PathType Leaf)) { Write-Err '找不到待验证的产物'; exit 7 }
Write-Step '6. 校验构建产物'
if (-not $isDesktop) {
    # 对比所选密钥的公钥证书，不能只确认 APK 上有任意签名。
    $keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
    $pem = & $keytool -exportcert -rfc -keystore $env:JIZHICHA_KEYSTORE_FILE -alias $env:JIZHICHA_KEY_ALIAS -storepass:env JIZHICHA_STORE_PASSWORD 2>$null
    if ($LASTEXITCODE -ne 0) { Write-Err '无法读取 Android 签名证书'; exit 8 }
    $der = [Convert]::FromBase64String(($pem | Where-Object { $_ -notmatch '^-----' }) -join '')
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $fingerprint = [BitConverter]::ToString($sha.ComputeHash($der)).Replace('-', '') }
    finally { $sha.Dispose() }
    & (Join-Path $releaseTools 'verify_release_apk.ps1') -Apk $artifact -ExpectedVersionName $versionName -ExpectedVersionCode $versionCode -ExpectedAbi $abi -ExpectedCertSha256 $fingerprint -AndroidSdk $env:ANDROID_HOME -RequireCompressedNativeLibs:$ForGitHub
    if ($LASTEXITCODE -ne 0) { Write-Err 'APK 校验失败，未交付'; exit 8 }
}
& $GateScript -Path $artifact -NoColor
if ($LASTEXITCODE -ne 0) {
    Write-Err '产物隐私检查失败，删除临时产物并中止发布'
    Remove-Item -LiteralPath $artifact -Force
    exit 8
}

Write-Step "7. 完成 $outName"
if ($OutDir) {
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $destination = Join-Path $OutDir $outName
    Copy-Item -LiteralPath $artifact -Destination $destination -Force
    Write-Host ("  已输出: {0}" -f (Get-SafePathLabel $destination))
} else {
    Write-Host ("  产物: {0}" -f (Get-SafePathLabel $artifact))
}
if (-not $KeepWorkDir) {
    if ((Resolve-Path -LiteralPath $src).ProviderPath -ne $src -or
        (Get-Item -LiteralPath $src).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
        (Get-Item -LiteralPath $workRoot).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
        throw '拒绝清理重定向的脱敏工作目录'
    }
    Remove-Item -LiteralPath $src -Recurse -Force
}
exit 0
