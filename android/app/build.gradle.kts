import java.io.FileInputStream
import java.security.KeyStore

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeystoreFile = file("C:/Users/cxshcolu/cadenza-release.keystore")
val releaseKeystorePassword = System.getenv("CADENZA_KEYSTORE_PASSWORD") ?: "cadenza123"
val detectedKeyAlias: String? = if (releaseKeystoreFile.exists()) {
    try {
        val ks = KeyStore.getInstance(KeyStore.getDefaultType())
        FileInputStream(releaseKeystoreFile).use { ks.load(it, releaseKeystorePassword.toCharArray()) }
        ks.aliases().toList().firstOrNull()
    } catch (_: Exception) {
        null
    }
} else null

val discordAar = file("../discord_social_sdk/lib/release/discord_partner_sdk.aar")

android {
    namespace = "com.cxshcolu.cadenza_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.cxshcolu.cadenza"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = 16842754
        versionName = "1.0.0"

        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        externalNativeBuild {
            cmake {
                cppFlags += "-std=c++17"
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    signingConfigs {
        if (releaseKeystoreFile.exists() && detectedKeyAlias != null) {
            create("release") {
                storeFile = releaseKeystoreFile
                storePassword = releaseKeystorePassword
                keyAlias = detectedKeyAlias
                keyPassword = releaseKeystorePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (releaseKeystoreFile.exists() && detectedKeyAlias != null) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

dependencies {
    implementation("androidx.browser:browser:1.8.0")
    if (discordAar.exists()) {
        implementation(files(discordAar))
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
