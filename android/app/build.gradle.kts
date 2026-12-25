import java.util.Properties
import java.io.FileInputStream

plugins {
id("com.android.application")
id("kotlin-android")
// The Flutter Gradle Plugin must be applied after Android and Kotlin.
id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")

if (keystorePropertiesFile.exists()) {
FileInputStream(keystorePropertiesFile).use {
keystoreProperties.load(it)
}
}

android {
namespace = "com.unaniacademy.unani_academy"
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
    applicationId = "com.unaniacademy.unani_academy"
    minSdk = flutter.minSdkVersion
    targetSdk = flutter.targetSdkVersion
    versionCode = flutter.versionCode
    versionName = flutter.versionName
}

signingConfigs {
    create("release") {
        val aliasValue = keystoreProperties.getProperty("keyAlias")
        val keyPasswordValue = keystoreProperties.getProperty("keyPassword")
        val storeFileValue = keystoreProperties.getProperty("storeFile")
        val storePasswordValue = keystoreProperties.getProperty("storePassword")

        require(!aliasValue.isNullOrBlank()) {
            "Missing keyAlias in android/key.properties"
        }
        require(!keyPasswordValue.isNullOrBlank()) {
            "Missing keyPassword in android/key.properties"
        }
        require(!storeFileValue.isNullOrBlank()) {
            "Missing storeFile in android/key.properties"
        }
        require(!storePasswordValue.isNullOrBlank()) {
            "Missing storePassword in android/key.properties"
        }

        keyAlias = aliasValue
        keyPassword = keyPasswordValue
        storeFile = rootProject.file(storeFileValue)
        storePassword = storePasswordValue

        require(storeFile!!.exists()) {
            "Release keystore not found: ${storeFile!!.absolutePath}"
        }
    }
}

buildTypes {
    release {
        // Always use the release key. Never fall back to debug signing.
        signingConfig = signingConfigs.getByName("release")
    }
}

}

flutter {
source = "../.."
}
