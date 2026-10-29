import java.util.Properties

plugins {
    id("com.android.application")
}

// Release signing from keystore.properties (gitignored): storeFile,
// storePassword, keyAlias, keyPassword. Without it, release builds are unsigned.
val keystore = rootProject.file("keystore.properties").takeIf { it.exists() }?.let { file ->
    Properties().apply { file.inputStream().use(::load) }
}

android {
    namespace = "com.forcefidele.akkhara"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.forcefidele.akkhara.keyboard"
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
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
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("release")
        }
    }

    // Libraries stay uncompressed in the APK and load from it, so they
    // aren't extracted a second time on install (the engine is 55 MB).
    packaging { jniLibs { useLegacyPackaging = false } }
}
