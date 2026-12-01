import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()

if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "io.github.caolib.kira"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "io.github.caolib.kira"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        val platformToAbi = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val targetPlatforms = (project.findProperty("target-platform") as String?)
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()
        // 本仓库仅发布维护单一 arm64-v8a 版本；若显式传入 target-platform（如调试模拟器）则按传入值编译。
        val resolvedAbis = targetPlatforms
            .mapNotNull { platformToAbi[it] }
            .ifEmpty { listOf("arm64-v8a") }
        ndk {
            abiFilters.addAll(resolvedAbis)
        }
        externalNativeBuild {
            cmake {
                cppFlags("-std=c++17")
                abiFilters(*resolvedAbis.toTypedArray())
            }
        }
    }

    // Flutter 3.44.2 FlutterPlugin.kt 的 configureAbiWithoutSplits 会覆写 defaultConfig.ndk.abiFilters，
    // 在此通过 packaging.jniLibs.excludes 硬排除非目标架构的 .so，确保单架构 APK 不夹带多余原生库。
    packaging {
        val platformToAbi = mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )
        val allKnownAbis = listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
        val targetPlatforms = (project.findProperty("target-platform") as String?)
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()
        val resolvedAbis = targetPlatforms
            .mapNotNull { platformToAbi[it] }
            .ifEmpty { listOf("arm64-v8a") }
        val excludedAbis = allKnownAbis.filterNot { it in resolvedAbis }
        jniLibs {
            excludedAbis.forEach { abi ->
                excludes += "lib/$abi/*.so"
                excludes += "**/lib/$abi/*.so"
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore) {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // 仅维护与发布单一 arm64-v8a 版本。
            signingConfig = if (hasReleaseKeystore) {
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
