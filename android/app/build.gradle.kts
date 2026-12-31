import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Release signing from keystore.properties (gitignored): storeFile,
// storePassword, keyAlias, keyPassword. Without it, release builds are unsigned.
val keystore = rootProject.file("keystore.properties").takeIf { it.exists() }?.let { file ->
    Properties().apply { file.inputStream().use(::load) }
}

android {
    namespace = "com.forcefidele.akkhara"
    compileSdk = 37
    androidResources { ignoreAssetsPatterns.add("DonationKey.txt") }

    defaultConfig {
        applicationId = "com.forcefidele.akkhara.keyboard"
        minSdk = 28
        targetSdk = 36
        versionCode = 35
        versionName = "0.2.11"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Stamp the APK at build time, independently of when it is installed.
        buildConfigField("long", "BUILD_TIMESTAMP", "${System.currentTimeMillis()}L")
        // The Swift engine (../build-core.sh) is built for arm64 only.
        ndk { abiFilters += "arm64-v8a" }
    }

    signingConfigs {
        if (keystore != null) create("release") {
            storeFile = rootProject.file(keystore.getProperty("storeFile"))
            storePassword = keystore.getProperty("storePassword")
            keyAlias = keystore.getProperty("keyAlias")
            keyPassword = keystore.getProperty("keyPassword")
        }
    }

    buildTypes {
        // Shrunk in debug too: Compose's unshrunk code is 30 MB, too much for a test device's space.
        // Instrumented tests call internals R8 renames or drops: run them with -PnoMinify.
        debug {
            isMinifyEnabled = !project.hasProperty("noMinify")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
    }

    // Libraries stay uncompressed in the APK and load from it, so they
    // aren't extracted a second time on install (the engine is 55 MB).
    buildFeatures { compose = true; buildConfig = true }
    testOptions {
        unitTests.isIncludeAndroidResources = true
        // Robolectric's Android 16 shared-memory emulation needs this JDK access.
        unitTests.all { it.jvmArgs("--add-opens=java.base/jdk.internal.access=ALL-UNNAMED") }
    }

    packaging { jniLibs { useLegacyPackaging = false } }
}

dependencies {
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("com.google.errorprone:error_prone_annotations:2.47.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    // Material 3 Expressive (MaterialExpressiveTheme, flexible app bars, shape-morphing buttons).
    implementation("androidx.compose.material3:material3:1.5.0-beta02")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.core:core-splashscreen:1.0.1")
    // The drawn keys as separate buttons for TalkBack (KeyboardView's ExploreByTouchHelper).
    implementation("androidx.customview:customview:1.2.0")
    // Dictation's speech model (Dictation.kt).
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.31.1")
}
