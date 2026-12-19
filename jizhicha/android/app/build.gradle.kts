import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

val allowDebugSigning = System.getenv("ALLOW_DEBUG_SIGNING") == "true"

// 签名凭据：环境变量优先（CI 用），key.properties 仅作本地兼容回退，
// 且按新约定只放非敏感的 storeFile / keyAlias。
// 在这里（而不是在 buildTypes.release 内部）求值，是为了让「缺密钥」只在
// 真的要打包 release 时才报错 —— 否则连 `flutter analyze`、单元测试、
// `assembleDebug` 都会在配置阶段直接失败。
fun signingSecret(env: String, property: String): String? =
    System.getenv(env)?.takeIf { it.isNotBlank() }
        ?: keystoreProperties.getProperty(property)?.takeIf { it.isNotBlank() }

val releaseStoreFile = signingSecret("JIZHICHA_KEYSTORE_FILE", "storeFile")
val releaseStorePassword = signingSecret("JIZHICHA_STORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingSecret("JIZHICHA_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingSecret("JIZHICHA_KEY_PASSWORD", "keyPassword")
val hasReleaseKeystore = listOf(
    releaseStoreFile,
    releaseStorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { !it.isNullOrBlank() }
val debugSigningAllowed = allowDebugSigning && System.getenv("CI").isNullOrBlank()

val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val androidSdkPath = System.getenv("ANDROID_SDK_ROOT")
    ?: System.getenv("ANDROID_HOME")
    ?: localProperties.getProperty("sdk.dir")
    ?: throw GradleException("找不到 Android SDK；请配置 ANDROID_HOME 或 android/local.properties。")
val hostOs = System.getProperty("os.name").lowercase()
val ndkHostTag = when {
    hostOs.contains("windows") -> "windows-x86_64"
    hostOs.contains("linux") -> "linux-x86_64"
    else -> throw GradleException("Android 正式构建仅支持 Windows 或 Linux 构建主机。")
}
val linkerSuffix = if (hostOs.contains("windows")) ".cmd" else ""
val rustWorkspace = rootProject.projectDir.parentFile.resolve("huse-vpn-next")
val rustRemapFlags = listOf(
    "--remap-path-prefix=${rustWorkspace.absolutePath}=huse-vpn-next",
    "--remap-path-prefix=${System.getProperty("user.home")}=user-home",
).joinToString("\u001f")

val wechatAppId = providers.gradleProperty("JIZHICHA_WECHAT_APP_ID")
    .orElse(providers.environmentVariable("JIZHICHA_WECHAT_APP_ID"))
    .getOrElse("").trim()
require(wechatAppId.isEmpty() || wechatAppId.matches(Regex("wx[0-9a-fA-F]{16}"))) {
    "JIZHICHA_WECHAT_APP_ID 应为微信开放平台的移动应用 AppID"
}

android {
    namespace = "com.one.huaji"
    buildFeatures { buildConfig = true }
    // 编译目标显式升到 37（Android 17）：只影响编译期能看到哪些 API 与弃用告警，
    // 不改变运行时行为。Flutter 3.44.8 默认仍是 36，所以这里不跟默认走。
    compileSdk = 37
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.one.huaji"
        buildConfigField("String", "WECHAT_APP_ID", "\"$wechatAppId\"")
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Android 8.0 (API 26) is the minimum supported platform. This is
        // also the first Android version used by the mobile VPN service.
        minSdk = 26
        // 运行时 targetSdk 刻意保持 Flutter 默认（当前 36），不跟着 compileSdk 升到 37。
        // Android 17 对 targetSdk 37 的应用有若干**强制**行为变更（RemoteViews 位图内存
        // 上限超限直接崩溃、新增 ACCESS_LOCAL_NETWORK 运行时权限、后台音频限制等），
        // 必须先在 Android 17 真机逐项回归通过再升，否则升级动作本身就会引入崩溃。
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // 「缺密钥」的报错移到下面的 taskGraph 校验里：只在真的要打包 release
            // 时才失败，避免配置阶段就炸掉 analyze / 单测 / assembleDebug。
            if (hasReleaseKeystore) {
                val releaseSigning = signingConfigs.maybeCreate("release")
                releaseSigning.storeFile = file(releaseStoreFile!!)
                releaseSigning.storePassword = releaseStorePassword
                releaseSigning.keyAlias = releaseKeyAlias
                releaseSigning.keyPassword = releaseKeyPassword
                signingConfig = releaseSigning
            } else if (debugSigningAllowed) {
                // 仅本地内测；CI 与正式发布绝不静默使用 Debug 证书。
                signingConfig = signingConfigs.getByName("debug")
            }
            // 其余情况：保持未签名。真正打包 release 时由下面校验报错。

            // ==================== R8 混淆 + 资源压缩 ====================
            //
            // 背景：在这之前 release {} 只配了签名，从未设置 isMinifyEnabled，
            // 因此仓库里的 proguard-rules.pro 一直是**死配置**——规则文件从未被
            // 引用，release 包实际上没有经过任何混淆/裁剪。下面三行才是真正的接线。
            //
            // ⚠️ 因果准确性（重要，勿再被交接文档误导）：项目文档曾把一次 Android
            // OCR 闪退归因于「proguard 规则缺失」，但真实原因是 OCR 会话被改成
            // **单线程（intraOpNumThreads=1）并关闭 CPU arena**，从而避开并发建会话
            // 时的原生竞态与内存峰值——修好它的时候 R8 根本没生效（isMinifyEnabled
            // 未开启、规则文件未被引用），所以那次修复不是 proguard 的功劳，也不能
            // 反过来当作「proguard 已经过验证」的证据。
            //
            // ⚠️ 本次接线会彻底改变 release 包的类名/方法名，凡是被反射、JNI、
            // 清单按名实例化的路径都可能直接崩。因此接线后**必须重新回归 release
            // 包的 OCR（flutter_onnxruntime + libonnxruntime.so）与 VPN
            // （CampusVpnService + libhuse_vpn_mobile_ffi.so）两条链路**，
            // debug 包与历史包通过都不构成 release 包的验证。
            isMinifyEnabled = true
            // 资源压缩：删除 R8 判定为未被引用的 res 资源。必须与 isMinifyEnabled
            // 同时开启（它依赖 R8 的用法分析结果），单独开启无效。
            isShrinkResources = true
            proguardFiles(
                // optimize 版默认规则：在基础 keep 规则之上多一轮代码优化，
                // 也是 Flutter/AGP 官方推荐的 release 组合。
                getDefaultProguardFile("proguard-android-optimize.txt"),
                // 应用自己的 keep 规则，见 android/app/proguard-rules.pro 的逐条说明。
                "proguard-rules.pro",
            )
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

// 单独构建两次，避免 --split-per-abi 对 versionCode 的历史偏移。
// Flutter 未指定目标时传入全部平台，保持默认只发 arm64 的行为。
val requestedPlatforms = providers.gradleProperty("target-platform").orNull?.split(",")?.toSet().orEmpty()
val releaseAbi = when (requestedPlatforms) {
    setOf("android-x64") -> "x86_64"
    emptySet<String>(), setOf("android-arm64"), setOf("android-arm", "android-arm64", "android-x64") -> "arm64-v8a"
    else -> null
}

// --target-platform 只约束 Flutter 自己的原生库。用 AGP 的变体打包规则同时过滤
// Rust 的 jniLibs 与 ONNX 等 AAR，切换 ABI 时 Gradle 也能正确重算任务输入。
androidComponents.onVariants(androidComponents.selector().withBuildType("release")) { variant ->
    val abi = releaseAbi ?: return@onVariants
    // Windows 下 Flutter 可能把 Gradle 环境变量名转成全大写。
    val githubApk = providers.gradleProperty("jizhichaGithubApk")
        .orElse(providers.gradleProperty("JIZHICHAGITHUBAPK"))
    if (githubApk.orNull.toBoolean()) {
        variant.packaging.jniLibs.useLegacyPackaging.set(true)
    }
    val excludedAbis = setOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64") - abi
    variant.packaging.jniLibs.excludes.addAll(excludedAbis.map { "**/$it/*.so" })
}

// 只有真的要产出 release 包时才要求签名凭据。
// 这样 `flutter analyze`、`testDebugUnitTest`、`assembleDebug` 在没有密钥的
// 干净 checkout / CI 上也能正常工作。
gradle.taskGraph.whenReady {
    val packagingRelease = allTasks.any { task ->
        task.project.path == project.path &&
            (
                task.name.startsWith("assembleRelease") ||
                    task.name.startsWith("bundleRelease") ||
                    task.name.startsWith("packageRelease")
                )
    }
    if (packagingRelease && (releaseAbi == null || providers.gradleProperty("split-per-abi").orNull.toBoolean())) {
        throw GradleException("请分别用 --target-platform android-arm64 或 android-x64 构建单架构发布包。")
    }
    if (packagingRelease && !hasReleaseKeystore && !debugSigningAllowed) {
        throw GradleException(
            "正式 Android Release 需要 JIZHICHA_* signing 环境变量或 " +
                "android/key.properties 中的独立 release keystore；" +
                "CI 中禁止 ALLOW_DEBUG_SIGNING。",
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.tencent.mm.opensdk:wechat-sdk-android:6.8.44")
    implementation("androidx.webkit:webkit:1.15.0")
    // JVM 单测只覆盖纯函数（提醒时刻/跨周换算/格式解析），不依赖设备或 Android 框架。
    testImplementation("junit:junit:4.13.2")
    // Android 的 android.jar 里 org.json 是「抛异常的空壳」，单测里必须换成
    // 真实实现，否则 JSONObject 一构造就抛 "not mocked"。
    testImplementation("org.json:json:20250107")
}

flutter {
    source = "../.."
}

// 每次 Android 构建都先核对 Rust 源码并同步对应 ABI 的原生库，避免把旧 .so
// 误装进新 APK。Cargo 自己负责增量编译，因此源文件未变化时开销很小。
val selectedRustTargets = mapOf(
    "android-arm64" to Triple("Arm64", "aarch64-linux-android", "arm64-v8a"),
    "android-arm" to Triple("ArmV7", "armv7-linux-androideabi", "armeabi-v7a"),
    "android-x64" to Triple("X64", "x86_64-linux-android", "x86_64"),
).filterKeys { requestedPlatforms.isEmpty() || it in requestedPlatforms }
val rustAndroidBuildTasks = selectedRustTargets.values.map { (taskSuffix, rustTarget, androidAbi) ->
    tasks.register<Exec>("buildRustAndroid$taskSuffix") {
        group = "build"
        description = "Build and sync huse-vpn-mobile-ffi for $androidAbi"
        workingDir(rustWorkspace)

        val linkerTarget = if (rustTarget == "armv7-linux-androideabi") {
            "armv7a-linux-androideabi"
        } else {
            rustTarget
        }
        val linker = File(
            androidSdkPath,
            "ndk/${flutter.ndkVersion}/toolchains/llvm/prebuilt/$ndkHostTag/bin/" +
                "${linkerTarget}26-clang$linkerSuffix",
        )
        val archiver = File(
            androidSdkPath,
            "ndk/${flutter.ndkVersion}/toolchains/llvm/prebuilt/$ndkHostTag/bin/" +
                "llvm-ar${if (hostOs.contains("windows")) ".exe" else ""}",
        )
        val builtLibrary = rustWorkspace.resolve(
            "target/$rustTarget/release/libhuse_vpn_mobile_ffi.so",
        )
        val packagedLibrary = project.file(
            "src/main/jniLibs/$androidAbi/libhuse_vpn_mobile_ffi.so",
        )

        inputs.files(
            rustWorkspace.resolve("Cargo.toml"),
            rustWorkspace.resolve("Cargo.lock"),
            rustWorkspace.resolve("core/Cargo.toml"),
            rustWorkspace.resolve("mobile-ffi/Cargo.toml"),
            fileTree(rustWorkspace.resolve("core/src")),
            fileTree(rustWorkspace.resolve("mobile-ffi/src")),
        )
        inputs.property("rustTarget", rustTarget)
        inputs.property("ndkVersion", flutter.ndkVersion)
        inputs.property("rustRemapFlags", rustRemapFlags)
        outputs.file(packagedLibrary)

        doFirst {
            if (!linker.isFile) {
                throw GradleException("找不到 Android NDK linker：${linker.absolutePath}")
            }
            if (!archiver.isFile) {
                throw GradleException("找不到 Android NDK archiver：${archiver.absolutePath}")
            }
            packagedLibrary.parentFile.mkdirs()
        }
        val normalizedRustTarget = rustTarget.replace('-', '_')
        environment(
            "CARGO_TARGET_${normalizedRustTarget.uppercase()}_LINKER",
            linker.absolutePath,
        )
        environment("CC_$normalizedRustTarget", linker.absolutePath)
        environment("AR_$normalizedRustTarget", archiver.absolutePath)
        environment("CARGO_ENCODED_RUSTFLAGS", rustRemapFlags)
        commandLine(
            if (hostOs.contains("windows")) "cargo.exe" else "cargo",
            "build",
            "--package",
            "huse-vpn-mobile-ffi",
            "--release",
            "--target",
            rustTarget,
        )
        doLast {
            if (!builtLibrary.isFile) {
                throw GradleException("Rust 构建未生成：${builtLibrary.absolutePath}")
            }
            builtLibrary.copyTo(packagedLibrary, overwrite = true)
        }
    }
}

tasks.configureEach {
    if (name.startsWith("merge") && name.endsWith("JniLibFolders")) {
        dependsOn(rustAndroidBuildTasks)
    }
}
