# 构建与发布检查

[返回项目首页](../../README.md) · [Android CI](../../.github/workflows/android-release.yml) · [Windows CI](../../.github/workflows/windows-release.yml)

在仓库根目录打开 PowerShell 7。以下命令只在本机生成文件，不会提交代码、创建标签或上传到 GitHub。

## 环境

| 构建目标 | 所需工具 |
| --- | --- |
| 共用 | Git、Flutter 3.44.8、Rustup。Rust 版本和目标见 [rust-toolchain.toml](../huse-vpn-next/rust-toolchain.toml) |
| Windows x64 | Windows x64 构建机、Visual Studio 的「使用 C++ 的桌面开发」工作负载、Windows SDK 和 CMake |
| Android | JDK 17 或兼容的 Android Studio JBR、Android SDK 37、Build Tools 36、NDK 28.2.13676358，配置 `ANDROID_HOME` |

[脱敏构建脚本](build_release_sanitized.ps1) 使用 Windows 的 `robocopy`。Linux 上构建 Android 请参考上方的 Android CI。调试 Flutter 界面和运行单元测试无需正式签名。

### Android 签名

在本机配置以下环境变量，签名文件请放在仓库与临时构建目录之外。进程中的值优先，缺少时读取 Windows 用户环境变量。Windows 构建不检查这些变量。

| 环境变量 | 用途 |
| --- | --- |
| `JIZHICHA_KEYSTORE_FILE` | 签名文件的绝对路径 |
| `JIZHICHA_KEY_ALIAS` | 密钥别名 |
| `JIZHICHA_STORE_PASSWORD` | 密钥库口令 |
| `JIZHICHA_KEY_PASSWORD` | 私钥口令 |

自行编译时使用自己的密钥。覆盖安装需要匹配已有应用的签名，正式发布应沿用上一个正式版的签名。GitHub Actions 只使用临时测试密钥，不要将 CI 的 APK 作为正式更新包。

## 调试与脱敏

| 用途 | 启动方式 | 数据范围 |
| --- | --- | --- |
| 只看界面、演示课表和成绩 | Windows 运行 `jizhicha.exe --demo`，或 Flutter 使用下面的命令 | 跳过账号初始化、校园网连接与更新检查，只在内存中使用虚构数据 |
| 日常使用及实际登录 | 正常启动 | 使用个人账号、课表和成绩，密码默认遮挡 |

```powershell
# 在包含 pubspec.yaml 的 jizhicha 目录内运行。Android 使用对应设备 ID 替换 windows。
flutter run -d windows --dart-define=JIZHICHA_DEMO=true
```

演示数据不会写回个人课表。

应用的异常日志和连接日志仅使用固定类别与阶段，避免输出原始错误和服务器回显。请勿直接分享调试器中的变量、网络抓包、原始 HTML、导出文件或系统级日志。

## 构建发布包

先同步更新 [pubspec.yaml](../pubspec.yaml) 的 `version` 和 [update_check.dart](../lib/update_check.dart) 的 `currentAppVersion`。每次正式版递增构建号。历史上 v1.0.9 的 x86_64 包使用了 14900，高于 v1.1.1 ARM64 的 13001，因此 v1.1.2 从 15000 起步。调试同一功能时保持对外版本号，内部构建号按覆盖安装需要单独递增。

```powershell
# 一次生成三个包以及 SHA256SUMS、SHA1SUMS
pwsh -NoProfile -File ./jizhicha/tool/build_release_sanitized.ps1 -Target all -OutDir ./release/internal/candidate
```

准备上传 GitHub Releases 时，在上述命令中加 `-ForGitHub`。Android 原生库由系统安装时解压，仍只需下载一个对应架构的 APK。省略该参数时本地构建方式不变；Windows 包不受影响。

只需一个平台时，将 `all` 换成下表的目标。单独构建默认选择 `android-arm64`，不会更新整套校验清单。

| 目标 | 输出文件 | 检查内容 |
| --- | --- | --- |
| `android-arm64` | `jizhicha-vX.Y.Z-arm64-v8a.apk` | 包名、两个版本字段、签名证书、ARM64 原生库 |
| `android-x64` | `jizhicha-vX.Y.Z-x86_64.apk` | 同上，要求所有必需原生库为 x86_64 |
| `windows-x64` | `jizhicha-vX.Y.Z-Windows-x64.zip` | EXE 版本、x64 二进制、运行库、资源及许可文件 |

- 两个 APK 分别执行 `flutter build apk --release --target-platform android-arm64` 和 `flutter build apk --release --target-platform android-x64`。请勿合用 `--split-per-abi`。手工编译时，两次构建会写到同名文件，应先保存第一份。
- Windows 执行 `flutter build windows --release`，随后由 [打包脚本](../../tool/package_windows.ps1) 检查并压缩整个运行目录。文件名保留大写的 `Windows`，方便旧客户端识别。
- `-Target all` 的校验清单仅覆盖本版本的三个安装包。为每个版本选择独立输出目录，三个目标都成功后再分发。

## 发布前验证

```powershell
Push-Location ./jizhicha
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
Pop-Location

pwsh -NoProfile -File ./jizhicha/tool/check_pii.ps1 -NoValueInOutput
pwsh -NoProfile -File ./jizhicha/tool/test_check_pii.ps1
pwsh -NoProfile -File ./jizhicha/tool/check_release_artifacts.ps1 -Path ./release/internal/candidate
```

若 Windows 未开启开发者模式，Flutter 首次解析依赖后可能无法创建插件链接。脱敏脚本会尝试[用目录联接补齐插件路径](../../tool/prepare_windows_plugins.ps1)，再重新解析锁定的依赖。

[APK 检查脚本](../../tool/verify_release_apk.ps1) 还可以单独验证一个包。传入 `-ExpectedCertSha256` 可以比对上个版本的证书指纹。

```powershell
pwsh -NoProfile -File ./tool/verify_release_apk.ps1 `
  -Apk ./release/internal/candidate/jizhicha-v1.1.2-x86_64.apk `
  -ExpectedVersionName 1.1.2 -ExpectedVersionCode 15004 -ExpectedAbi x86_64
```

正式发布前，在对应设备上检查启动、旧版覆盖安装、校园连接、登录、课表与成绩同步、更新包选择。Windows 需要完整解压再运行，Android 上应分别检查 ARM64 和 x86_64。测试时不要将个人数据写入截图或发布说明。

## 为什么使用临时构建目录

Dart AOT 快照与原生插件可能包含编译机的绝对路径。脚本将源码复制到独立的中性路径，排除本地配置、签名文件、内部资料、旧原生库及构建缓存，再从源码编译。检查脚本扫描 APK 中的 `libapp.so` 和 DEX，以及 Windows ZIP 中的 `data/app.so` 和本项目构建的关键 DLL。

| 参数 | 用途 |
| --- | --- |
| `-SanitizeRoot` | 临时工作区根目录，默认 `C:\build`。同版本、同目标重建时会清理上次的临时目录 |
| `-Version` | 可选，校验版本与 pubspec 一致，例如 `1.1.2` 或 `1.1.2+15002` |
| `-OutDir` | 保存通过检查的成品。构建全部平台时必须指定 |
| `-Force` | 允许带未提交改动构建，适合本地测试 |
| `-NoCopy -SkipBuild` | 仅复核已有的临时构建，Windows 会重新打包。发布时请从干净工作区重新构建 |
| `-KeepWorkDir:$false` | 拷出成品后清理工作目录，需配合 `-OutDir` |

[产物检查脚本](check_release_artifacts.ps1) 支持单个 APK、Windows ZIP 或整个目录。退出码 `0` 表示通过，`1` 表示发现可疑路径或无法完成扫描，`2` 表示参数或路径错误。遇到异常请根据日志中的条目和规则排查构建目录及依赖缓存。新增 Android 组件名时，先核实是否为公开的应用标识，再更新 `$AllowedSelfIdentifiers` 的精确匹配项。
