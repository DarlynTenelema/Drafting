import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val apiBaseUrl: String = (
    project.findProperty("API_BASE_URL") as String?
        ?: "https://drafting-production-0963.up.railway.app"
).trimEnd('/')

android {
    namespace = "com.drafting.app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.drafting.app"
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    signingConfigs {
        create("release") {
            val keystorePropertiesFile = rootProject.file("key.properties")
            val keystoreProperties = Properties()
            if (keystorePropertiesFile.exists()) {
                keystoreProperties.load(FileInputStream(keystorePropertiesFile))
            }

            val storeFilePath = keystoreProperties.getProperty("storeFile") ?: project.findProperty("RELEASE_STORE_FILE")?.toString()
            if (storeFilePath != null) {
                storeFile = file(storeFilePath)
            }
            storePassword = keystoreProperties.getProperty("storePassword") ?: project.findProperty("RELEASE_STORE_PASSWORD")?.toString()
            keyAlias = keystoreProperties.getProperty("keyAlias") ?: project.findProperty("RELEASE_KEY_ALIAS")?.toString()
            keyPassword = keystoreProperties.getProperty("keyPassword") ?: project.findProperty("RELEASE_KEY_PASSWORD")?.toString()
        }
    }

    buildTypes {
        debug {
            buildConfigField("String", "BASE_URL", "\"$apiBaseUrl\"")
        }
        release {
            buildConfigField("String", "BASE_URL", "\"$apiBaseUrl\"")
            val releaseSigning = signingConfigs.getByName("release")
            signingConfig = if (releaseSigning.storeFile != null && releaseSigning.storeFile!!.exists()) {
                releaseSigning
            } else {
                signingConfigs.getByName("debug")
            }
            // Activar R8 (optimización + ofuscación DEX requerida por Google Play) con reglas JNI en proguard-rules.pro
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.google.android.play:app-update:2.1.0")
    implementation("com.google.android.play:app-update-ktx:2.1.0")
    // OCR 100% offline (< 60 ms) para Visión Local del draft de Wild Rift
    implementation("com.google.mlkit:text-recognition:16.0.1")
    // WR-VisionNet: Clasificador neuronal ONNX 100% offline (144 clases, 20 slots en 1 batch)
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.22.0")
    implementation("com.llamatik:library-android:0.15.0") {
        exclude(group = "androidx.lifecycle", module = "lifecycle-runtime-compose")
        exclude(group = "androidx.lifecycle", module = "lifecycle-runtime-compose-android")
    }
    // Chat de Voz en Tiempo Real (WebRTC SFU audio-only para Wild Rift, incluye OkHttp WebSocket)
    implementation("io.livekit:livekit-android:2.13.0")
}
