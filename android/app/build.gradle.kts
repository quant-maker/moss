plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.moss.moss"
    compileSdk = flutter.compileSdkVersion

    // A thin JNI around MNN, not the full chat app.
    externalNativeBuild {
        cmake {
            path("src/main/cpp/CMakeLists.txt")
            arguments += listOf(
                "-DMNN_DEP_DIR=${rootDir.path}/mnn-android",
                "-DMNN_SRC_DIR=${rootDir.path}/mnn-src",
                "-DANDROID_STL=c++_shared",
                "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",
            )
        }
    }

    sourceSets.getByName("main").jniLibs.srcDir("${rootDir.path}/mnn-android")
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    androidResources {
        // sherpa_onnx ships a 14.5 MB web wasm; Android never loads it.
        ignoreAssetsPatterns += "*.wasm"
    }

    // onnxruntime-android 的 AAR 里带 4 个 ABI 的 .so，我们只要 arm64。
    // packaging.jniLibs.excludes 对 AAR 里的原生库不管用（试过：armeabi-v7a
    // 那份照样进了 APK，多出 15 MB），所以在合并之后自己再裁一刀。
    // 注意必须删「合并产物」，删源 AAR 会被下一次解包还原。
    tasks.matching { it.name.startsWith("merge") && it.name.endsWith("NativeLibs") }.configureEach {
        doLast {
            val dropAbis = setOf("armeabi-v7a", "x86", "x86_64")
            outputs.files.files.forEach { root ->
                if (!root.exists()) return@forEach
                root.walkTopDown().filter { it.isFile && it.extension == "so" }.forEach { so ->
                    if (so.parentFile?.name in dropAbis) so.delete()
                }
            }
        }
    }

    packaging {
        jniLibs {
            // **把 .so 解出来放文件系统，别直接从 apk 里 mmap。**
            // 主人手机的体检单上一直是：
            //   dlopen failed: cannot locate symbol "OrtGetApiBase"
            //   referenced by ".../base.apk!/lib/arm64-v8a/libonnxruntime4j_jni.so"
            // 这条路径里的 base.apk! 就是"没解包、直接从 apk 映射"的样子：
            // jni shim 找依赖的 libonnxruntime.so 时拿不到符号表里的东西。
            // 解包之后走 /data/app/.../lib/arm64 里的真文件，链接器按老规矩找，
            // 和绝大多数 App 一样。多占约 30 MB 存储，换超分能用，值。
            useLegacyPackaging = true
            // ndk.abiFilters alone did not prune the AAR-provided .so files.
            excludes += setOf("lib/armeabi-v7a/**", "lib/x86_64/**")
            // sherpa_onnx 的安卓包自带一份 libonnxruntime.so，onnxruntime 插件也带一份，
            // 合并时报 "2 files found with path lib/arm64-v8a/libonnxruntime.so"。
            // 保留一份就行：ORT 的 C API 向后兼容，新库能满足 sherpa 请求的旧 ABI；
            // 反过来（用 sherpa 的旧库去满足插件的 1.28）会拿到 null。
            pickFirsts += "**/libonnxruntime.so"
        }
        resources {
            excludes += setOf("**/*.wasm")
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.moss.moss"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = (project.findProperty("versionCode") as String?)?.toInt() ?: flutter.versionCode
        versionName = (project.findProperty("versionName") as String?) ?: flutter.versionName
        // Ship only the ABI real phones use; armeabi-v7a + x86_64 add ~48 MB.
        ndk { abiFilters += listOf("arm64-v8a") }
    }

    // 钥匙库文件名跟着项目改了，但别名和口令仍是当年建它时的 feiyu——
    // .jks 里存的就是这个别名，改了就对不上。
    // One fixed key for every build (local + CI). Otherwise each machine signs
    // with its own debug key and Android refuses to install the update.
    signingConfigs {
        create("moss") {
            val ks = file("../keystore/moss-release.jks")
            if (ks.exists()) {
                storeFile = ks
                storePassword = "feiyu2026"
                keyAlias = "feiyu"
                keyPassword = "feiyu2026"
            }
        }
    }

    buildTypes {
        release {
            // **别打开这两个开关。** Flutter 的插件注册是按类名反射找的：
            // 一旦 R8 压缩/重命名把插件类弄掉，注册会静默失败（异常被吞掉），
            // 表现就是所有插件通道全灭——prefs / 录音 / 朗读 / WebView 全不可用，
            // 而 native 库照常（语音库、onnx 都能加载）。2026-12-15 主人手机上
            // 就是这个现象，查了很久才发现是打包阶段把插件弄没了。
            // 安装包主要体积在 flutter_assets 和 .so 上，关掉这两个几乎不涨体积。
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = if (file("../keystore/moss-release.jks").exists()) {
                signingConfigs.getByName("moss")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

// ignoreAssetsPatterns does not reach the flutter_assets tree, so drop the web
// wasm (14.5 MB raw) right before assets are merged. Android never loads it.
tasks.matching { it.name == "mergeReleaseAssets" }.configureEach {
    doFirst {
        delete(file("$buildDir/intermediates/flutter/release/flutter_assets/packages/sherpa_onnx_web"))
    }
}

