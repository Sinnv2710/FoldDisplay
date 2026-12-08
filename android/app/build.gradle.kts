plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// One version for both apps: the VERSION file at the repo root (bumped by the release workflow).
val appVersion = rootProject.file("../VERSION").readText().trim()
val (vMajor, vMinor, vPatch) = appVersion.split(".").map { it.toInt() }

android {
    namespace = "app.folddisplay"
    compileSdk = 36
    androidResources { noCompress += "zip" }   // the Mac app zip must stay stored so it can be opened as a file descriptor
    defaultConfig {
        applicationId = "app.folddisplay"
        minSdk = 30
        targetSdk = 36
        versionCode = vMajor * 10000 + vMinor * 100 + vPatch
        versionName = appVersion
        ndk { abiFilters += "arm64-v8a" }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }
    kotlinOptions { jvmTarget = "21" }
}
