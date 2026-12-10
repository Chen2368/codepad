plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.chaquo.python")
}

android {
    namespace = "com.codepad.codepad"
    compileSdk = flutter.compileSdkVersion

    // 签名：AGP 默认从 %USERPROFILE%\.android\debug.keystore 读取调试签名，
    // 本机该目录不可写（且要求“不碰 C 盘”），所以把调试密钥库放进项目里。
    // 用 keytool 生成，口令沿用 Android 惯例 android / androiddebugkey。
    signingConfigs {
        // ---- 发布签名：**同一个密钥库**，本机与 CI 共用 ----
        // 以前 release 借用调试签名，而调试密钥库每个环境各不相同（GitHub runner
        // 每次都是新 VM、现生成 ~/.android/debug.keystore），于是每次更新都是
        // 「签名不一致，请先卸载」—— 卸载还会删掉用户工程，代价太大。
        // 现在把发布密钥库放进仓库，`flutter build apk --release` 和 CI 产出
        // 的 APK 用同一个证书，可以直接覆盖安装。
        // 口令固定写在版本库里（个人项目、仓库公开）：换签名请重新生成并同步这里。
        create("release") {
            storeFile = file("codepad-release.jks")
            storePassword = "codepad2026"
            keyAlias = "codepad"
            keyPassword = "codepad2026"
        }

        // 调试签名：本机 %USERPROFILE%\.android 不可写，用项目内的调试密钥库。
        if (file("codepad-debug.keystore").exists()) {
            getByName("debug") {
                storeFile = file("codepad-debug.keystore")
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.codepad.codepad"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Python 解释器是原生组件。只保留 arm64：先 clear 再 add，
        // 否则 Chaquopy 会把三个 ABI 的 libpython 全打进来（实测 31.5 MB → 约 18 MB）。
        ndk {
            abiFilters.clear()
            abiFilters.add("arm64-v8a")
        }
    }

    buildTypes {
        release {
            // 正式签名：与 CI 同一个密钥库，升级不需要卸载。
            signingConfig = signingConfigs.getByName("release")
            // R8 精简开着（Flutter release 默认如此）。必须配合 proguard-rules.pro
            // 里的 -keep，否则 Python 侧反射调用的方法会被删掉：input() 报
            // readLine 不存在、print 也可能静默消失。
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    // 关键：Phase 3 把 tcc 编译器以 libtcc.so 的形式放在 jniLibs，
    // 必须强制解压到 nativeLibraryDir（该目录可执行），否则新版 AGP 默认
    // 直接从 APK 页面映射，不会产生可执行文件。
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

// NDK 版本由 Flutter 的 Gradle 插件自动注入（3.47 对应 28.2.13676358），
// 这里不要覆盖；本机已把 NDK 装在 E:\renwu\toolchain\android-sdk\ndk\ 下。

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // FileProvider：自动更新把 APK 交给系统安装器（Android 7+ 不能直接传 file://）
    implementation("androidx.core:core:1.13.1")
}

// Chaquopy：只装标准库（不 pip 装第三方包，控制体积；后续要 numpy 再单独加）
chaquopy {
    defaultConfig {

        // 指定 Python 源码目录（默认就是 src/main/python，这里写清楚便于阅读）
        sourceSets {
            getByName("main") {
                srcDir("src/main/python")
            }
        }
    }
}