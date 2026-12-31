import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    val propsFile = listOf(
        rootProject.file("keystore.properties"),
        rootProject.file("key.properties"),
    ).firstOrNull { it.isFile }
    if (propsFile != null) {
        propsFile.inputStream().use { load(it) }
    }
}
val releaseStorePath = System.getenv("AUTONITOR_KEYSTORE_PATH")
    ?: System.getenv("AWACAST_KEYSTORE_PATH")
    ?: keystoreProperties.getProperty("storeFile")
    ?: keystoreProperties.getProperty("keystorePath")
val releaseStorePassword = System.getenv("AUTONITOR_STORE_PASSWORD")
    ?: System.getenv("AWACAST_STORE_PASSWORD")
    ?: keystoreProperties.getProperty("storePassword")
val releaseKeyAlias = System.getenv("AUTONITOR_KEY_ALIAS")
    ?: System.getenv("AWACAST_KEY_ALIAS")
    ?: keystoreProperties.getProperty("keyAlias")
val releaseKeyPassword = System.getenv("AUTONITOR_KEY_PASSWORD")
    ?: System.getenv("AWACAST_KEY_PASSWORD")
    ?: keystoreProperties.getProperty("keyPassword")
val hasReleaseSigning = !releaseStorePath.isNullOrBlank() &&
    file(releaseStorePath).isFile &&
    !releaseStorePassword.isNullOrBlank() &&
    !releaseKeyAlias.isNullOrBlank() &&
    !releaseKeyPassword.isNullOrBlank()

android {
    namespace = "com.nl8526.autonitor"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.nl8526.autonitor"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

// ---------------------------------------------------------------------------
// 内置 Rust 网络库（net-rust）：取代远程 curl_cffi FastAPI 代理。
// 只编译本次构建需要的 ABI（flutter build --target-platform 会传入 `target-platform`）。
// ---------------------------------------------------------------------------
val rustNetAbis: List<String> = (project.findProperty("target-platform") as String?)
    ?.split(",")
    ?.mapNotNull {
        when (it.trim()) {
            "android-arm64" -> "arm64-v8a"
            "android-arm" -> "armeabi-v7a"
            "android-x64" -> "x86_64"
            else -> null
        }
    }
    ?.takeIf { it.isNotEmpty() }
    ?: listOf("arm64-v8a", "armeabi-v7a", "x86_64")

val buildRustNet = tasks.register("buildRustNet") {
    val rustDir = rootProject.layout.projectDirectory.dir("../net-rust").asFile
    val outDir = layout.projectDirectory.dir("src/main/jniLibs").asFile
    inputs.dir(rustDir.resolve("src"))
    inputs.file(rustDir.resolve("Cargo.toml"))
    inputs.property("abis", rustNetAbis)
    outputs.dir(outDir)

    doLast {
        if (System.getenv("AUTONITOR_SKIP_RUST_BUILD") == "true" &&
            rustNetAbis.all { File(outDir, "$it/libautonitor_net.so").isFile }) {
            logger.lifecycle("Skipping net-rust build (cached jniLibs present for $rustNetAbis).")
            return@doLast
        }
        val isWindows = System.getProperty("os.name").lowercase().contains("win")
        val exe = if (isWindows) ".exe" else ""
        val cmd = if (isWindows) ".cmd" else ""

        val sdkRoot = System.getenv("ANDROID_HOME") ?: System.getenv("ANDROID_SDK_ROOT")
            ?: Properties().also { p ->
                rootProject.file("local.properties").takeIf { it.isFile }?.reader()?.use(p::load)
            }.getProperty("sdk.dir")
            ?: throw GradleException("Android SDK not found")
        val ndkRoot = System.getenv("ANDROID_NDK_HOME")?.takeIf { File(it).isDirectory }?.let(::File)
            ?: File(sdkRoot, "ndk").listFiles()?.filter { it.isDirectory }?.maxByOrNull { it.name }
            ?: throw GradleException("Android NDK not found under $sdkRoot/ndk")
        val hostTag = when {
            isWindows -> "windows-x86_64"
            System.getProperty("os.name").lowercase().contains("mac") -> "darwin-x86_64"
            else -> "linux-x86_64"
        }
        val llvmBin = File(ndkRoot, "toolchains/llvm/prebuilt/$hostTag/bin")

        val cargo = sequenceOf(
            System.getenv("CARGO")?.let(::File),
            System.getenv("CARGO_HOME")?.let { File(it, "bin/cargo$exe") },
            File(System.getProperty("user.home"), ".cargo/bin/cargo$exe"),
        ).filterNotNull().firstOrNull { it.isFile }?.absolutePath ?: "cargo$exe"

        val abiMap = mapOf(
            "arm64-v8a" to Triple("aarch64-linux-android", "aarch64-linux-android26-clang", "AARCH64_LINUX_ANDROID"),
            "armeabi-v7a" to Triple("armv7-linux-androideabi", "armv7a-linux-androideabi26-clang", "ARMV7_LINUX_ANDROIDEABI"),
            "x86_64" to Triple("x86_64-linux-android", "x86_64-linux-android26-clang", "X86_64_LINUX_ANDROID"),
        )
        val targetRoot = System.getenv("CARGO_TARGET_DIR")?.takeIf { it.isNotBlank() }?.let(::File)
            ?: File(rustDir, "target")

        for (abi in rustNetAbis) {
            val (triple, clangName, envKey) = abiMap.getValue(abi)
            val clang = sequenceOf(File(llvmBin, clangName + cmd), File(llvmBin, clangName + exe), File(llvmBin, clangName))
                .firstOrNull { it.isFile } ?: throw GradleException("NDK clang not found for $abi in $llvmBin")
            val pb = ProcessBuilder(
                cargo, "build", "--release", "--target", triple,
                "--manifest-path", File(rustDir, "Cargo.toml").absolutePath,
            )
            pb.directory(rustDir)
            pb.redirectErrorStream(true)
            pb.environment().apply {
                remove("BASH_ENV")
                put("CARGO_TARGET_DIR", targetRoot.absolutePath)
                put("CARGO_TARGET_${envKey}_LINKER", clang.absolutePath)
                put("CC_${triple.replace('-', '_')}", clang.absolutePath)
                put("AR_${triple.replace('-', '_')}", File(llvmBin, "llvm-ar$exe").absolutePath)
            }
            logger.lifecycle("Building net-rust ($triple -> $abi)...")
            val proc = pb.start()
            val log = proc.inputStream.bufferedReader().readText()
            if (proc.waitFor() != 0) throw GradleException("cargo build failed for $triple:\n$log")
            val so = File(targetRoot, "$triple/release/libautonitor_net.so")
            if (!so.isFile) throw GradleException("Missing $so")
            File(outDir, abi).also { it.mkdirs() }
            so.copyTo(File(outDir, "$abi/libautonitor_net.so"), overwrite = true)
        }
    }
}

tasks.configureEach {
    if (name.startsWith("merge") && name.endsWith("JniLibFolders")) {
        dependsOn(buildRustNet)
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
