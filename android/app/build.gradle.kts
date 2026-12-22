import java.util.Base64
import java.util.Properties
import java.io.FileInputStream
import java.security.KeyStore
import java.security.PrivateKey
import javax.naming.ldap.LdapName

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android Gradle plugin.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.chaquo.python")
}

chaquopy {
    defaultConfig { version = "3.11" }
    sourceSets.getByName("main") {
        srcDir(rootProject.file("../third_party/youtube_dl"))
        srcDir(rootProject.file("src/main/python"))
    }
}

// Direct Flutter builds also need the revision displayed in About, plus the
// mobile compile-time flag so Dart AOT tree-shakes desktop-only code.
val rawDartDefines = providers.exec {
    workingDir(rootProject.projectDir.parentFile)
    commandLine(
        "bash",
        "scripts/flutter_git_commit.sh",
        project.findProperty("dart-defines")?.toString().orEmpty(),
    )
}.standardOutput.asText.get().trim()
val mobileDefine = Base64.getEncoder().encodeToString("MUSES_MOBILE=true".toByteArray())
val existingDefines = rawDartDefines.split(",").filter { it.isNotBlank() }
val hasMobileDefine = existingDefines.any { entry ->
    runCatching { String(Base64.getDecoder().decode(entry)) }.getOrNull()
        ?.startsWith("MUSES_MOBILE=") == true
}
val buildDartDefines = (if (hasMobileDefine) existingDefines else existingDefines + mobileDefine)
    .joinToString(",")
project.extensions.extraProperties["dart-defines"] = buildDartDefines

// Flutter reads this when configuring variant tasks, after this build script.
// Keep release AOT debug data outside libapp.so; explicit paths and size analysis take precedence.
if (!project.hasProperty("split-debug-info") && !project.hasProperty("code-size-directory")) {
    project.extensions.extraProperties["split-debug-info"] =
        rootProject.file("../build/symbols/android").absolutePath
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// Validate before executing any release tasks, including native compilation.
// Debug builds do not require production credentials.
gradle.taskGraph.whenReady {
    val buildsRelease = allTasks.any {
        it.project == project && it.name.contains("Release")
    }
    if (buildsRelease) {
        check(keystorePropertiesFile.isFile) {
            "Release signing requires ignored android/key.properties and the original production keystore."
        }
        val requiredProperties = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        check(requiredProperties.all { !keystoreProperties.getProperty(it).isNullOrBlank() }) {
            "Release signing requires storeFile, storePassword, keyAlias and keyPassword."
        }
        val productionStore = file(keystoreProperties.getProperty("storeFile"))
        check(productionStore.isFile) { "Release signing keystore does not exist." }
        val storePassword = keystoreProperties.getProperty("storePassword").toCharArray()
        val keyPassword = keystoreProperties.getProperty("keyPassword").toCharArray()
        try {
            val store = KeyStore.getInstance(productionStore, storePassword)
            val alias = keystoreProperties.getProperty("keyAlias")
            check(store.getKey(alias, keyPassword) is PrivateKey)
            val certificate = store.getCertificate(alias) as java.security.cert.X509Certificate
            val usesDebugCertificate = LdapName(certificate.subjectX500Principal.name).rdns.any {
                it.type.equals("CN", ignoreCase = true) &&
                    it.value.toString().equals("Android Debug", ignoreCase = true)
            }
            check(!usesDebugCertificate)
        } catch (_: Exception) {
            // Do not include provider exceptions, paths or credentials in logs.
            throw GradleException(
                "Release signing validation failed. Check the original production keystore, passwords and alias; debug certificates are prohibited."
            )
        } finally {
            storePassword.fill('\u0000')
            keyPassword.fill('\u0000')
        }
    }
}

val rustBackendDir = rootProject.file("../rust_backend")
val dolbyDecoderDir = layout.buildDirectory.dir("generated/dolbyDecoder")
val rustAndroidAbis = providers.environmentVariable("MUSES_RUST_ANDROID_ABIS")
    .orElse("arm64-v8a,armeabi-v7a")
    .get()
    .split(",")
val supportedRustAndroidAbis = setOf("arm64-v8a", "armeabi-v7a")
val discordSdkEnabled = providers.environmentVariable("MUSES_DISCORD_SDK").orElse("1").get() != "0"
require(rustAndroidAbis.size == rustAndroidAbis.toSet().size) {
    "MUSES_RUST_ANDROID_ABIS must not contain duplicate ABIs"
}
require(rustAndroidAbis.all { it in supportedRustAndroidAbis }) {
    "MUSES_RUST_ANDROID_ABIS must contain only arm64-v8a and/or armeabi-v7a"
}

android {
    namespace = "com.musesapp.muses"
    compileSdk = 37
    ndkVersion = "30.0.16248370"

    androidResources {
        // Keep only Android resources for Muses's active UI locales.
        localeFilters += listOf(
            "en",
            "ko",
            "fr",
            "es",
            "es-rES",
            "de",
            "uk",
            "ru",
            "tr",
            "id",
            "in",
            "pt",
            "pt-rPT",
            "ja",
            "vi",
            "zh",
            "zh-rCN",
        )
        // AGP's default list, then Flutter assets Android never loads: desktop
        // and merged-surface glass shaders and media_kit's web player script.
        ignoreAssetsPattern =
            "!.svn:!.git:!.ds_store:!*.scc:.*:<dir>_*:!CVS:!thumbs.db:!picasa.ini:!*~" +
                ":!metaball_*:!liquid_glass_desktop.frag:!liquid_glass_border.frag" +
                ":!hls1.4.10.js"
    }

    buildFeatures {
        buildConfig = true
    }
    packaging {
        if (discordSdkEnabled) jniLibs.pickFirsts += "**/libdiscord_partner_sdk.so"
        resources {
            excludes += setOf(
                "DebugProbesKt.bin",
                "kotlin-tooling-metadata.json",
                "kotlin/**/*.kotlin_builtins",
                "META-INF/*.version",
                "META-INF/version-control-info.textproto",
                "META-INF/com/android/build/gradle/app-metadata.properties",
            )
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "4.1.2"
        }
    }

    sourceSets.getByName("main") {
        java.srcDirs(
            dolbyDecoderDir.get().dir("java").asFile,
            "src/rust/kotlin",
            rustBackendDir.resolve("target/bindings/kotlin"),
        )
        kotlin.srcDirs(
            "src/rust/kotlin",
            rustBackendDir.resolve("target/bindings/kotlin"),
            rootProject.file("../third_party/caption_extractor/app/src/main/java/com/podcasty/youtubeextractor/core"),
        )
        jniLibs.srcDir(dolbyDecoderDir.get().dir("jni").asFile)
        jniLibs.srcDir(rustBackendDir.resolve("target/android/jniLibs"))
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_25
        targetCompatibility = JavaVersion.VERSION_25
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")
                    ?.takeIf { it.isNotBlank() }?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            // V4 lives in a separate .apk.idsig file used for
            // `adb install --incremental`; the APK itself is unchanged.
            enableV4Signing = true
        }
    }

    defaultConfig {
        buildConfigField("boolean", "UPDATE_STAGING", (System.getenv("MUSES_UPDATE_STAGING") == "1").toString())
        applicationId = "com.musesapp.muses"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        minSdk = flutter.minSdkVersion
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=c++_static",
                    // Oboe's minimum predates the policies removed in CMake 4.
                    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
                )
            }
        }

        ndk {
            abiFilters.clear()
            abiFilters += rustAndroidAbis
        }
    }

    buildTypes {
        getByName("debug") {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            ndk {
                debugSymbolLevel = "FULL"
            }
        }

        getByName("profile") {
            ndk {
                debugSymbolLevel = "FULL"
            }
        }

        release {
            // For local builds: use release signing if key.properties exists.
            // For CI builds: supply the original signing configuration securely.
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            ndk {
                debugSymbolLevel = "FULL"
            }
        }
    }

    splits {
        abi {
            // ABI splits apply to APK builds only; AAB handles splits natively.
            isEnable = !gradle.startParameter.taskNames.any {
                it.contains("bundle", ignoreCase = true)
            }
            reset()
            include(*rustAndroidAbis.toTypedArray())
            isUniversalApk = true // Also generate universal APK
        }
    }
}

val buildRustBackend = tasks.register<Exec>("buildRustBackend") {
    workingDir(rootProject.projectDir.parentFile)
    commandLine("bash", "scripts/build_rust_backend.sh", "android")
    environment("MUSES_RUST_ANDROID_ABIS", rustAndroidAbis.joinToString(","))
    environment(
        "ANDROID_NDK_HOME",
        System.getenv("ANDROID_NDK_HOME")
            ?: android.sdkDirectory.resolve("ndk/30.0.16248370").absolutePath,
    )
    inputs.files(fileTree(rustBackendDir) {
        include("**/*.rs", "**/*.toml", "**/*.lock", "**/*.js", "**/*.tsv", "**/*.pem")
        exclude("target/**", "smoke/**")
    })
    inputs.property("MUSES_RUST_ANDROID_ABIS", rustAndroidAbis.joinToString(","))
    inputs.file(rootProject.file("../scripts/build_rust_backend.sh"))
    outputs.dir(rustBackendDir.resolve("target/bindings/kotlin"))
    outputs.dir(rustBackendDir.resolve("target/android/jniLibs"))
}
val buildDolbyDecoder = tasks.register<Exec>("buildDolbyDecoder") {
    val script = rootProject.file("../scripts/build_android_dolby.sh")
    val media3 = rootProject.extra["media3Version"].toString()
    val ndk = android.sdkDirectory.resolve("ndk/${android.ndkVersion}")
    commandLine(listOf("bash", script.absolutePath, dolbyDecoderDir.get().asFile.absolutePath,
        ndk.absolutePath, media3) + rustAndroidAbis)
    inputs.files(script, rootProject.file("../scripts/media3_ac4.patch"))
    inputs.property("media3", media3)
    inputs.property("abis", rustAndroidAbis)
    inputs.property("ndkVersion", android.ndkVersion.orEmpty())
    outputs.dirs(dolbyDecoderDir.map { it.dir("java") }, dolbyDecoderDir.map { it.dir("jni") })
}
tasks.named("preBuild").configure { dependsOn(buildRustBackend, buildDolbyDecoder) }

flutter {
    source = "../.."
}

dependencies {
    implementation("com.antonkarpenko:ffmpeg-kit-audio:2.3.0")
    compileOnly("org.checkerframework:checker-qual:4.4.0")
    val discordSdk = file("../../third_party/muses_discord/sdk/discord_partner_sdk.aar")
    if (discordSdkEnabled && discordSdk.exists()) {
        implementation(files(discordSdk))
    }
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("net.java.dev.jna:jna:5.19.1@aar")
    // Podcasty download & caption extraction engines (GPL-3.0 / Apache-2.0)
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("androidx.work:work-runtime-ktx:2.10.1")

    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.11.1")
    implementation("androidx.documentfile:documentfile:1.1.0")
    implementation("androidx.activity:activity-ktx:1.13.0")
    implementation("com.google.android.gms:play-services-cast-framework:23.0.0")
    // The root build pins every Media3 module, video_player_android's too.
    implementation("androidx.media3:media3-exoplayer:${rootProject.extra["media3Version"]}")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20260814")
    // Keep Flutter integration_test's older runner aligned with native tests.
    debugImplementation("androidx.test:runner:1.7.0")
    debugImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.media:media:1.8.0")
}
