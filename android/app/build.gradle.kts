import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}


// Release artifacts require an operator-owned keystore. Debug builds keep the
// standard debug signer; missing release credentials never fall back to it.
val releaseSigningProperties = Properties()
val releaseSigningFile = rootProject.file("key.properties")
if (releaseSigningFile.isFile) {
    releaseSigningFile.inputStream().use { releaseSigningProperties.load(it) }
}
val releaseSigningFields = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val releaseKeyStore = releaseSigningProperties.getProperty("storeFile")
    ?.takeIf { it.isNotBlank() }
    ?.let { rootProject.file(it) }
val releaseSigningConfigured = releaseSigningFile.isFile &&
    releaseSigningFields.all { !releaseSigningProperties.getProperty(it).isNullOrEmpty() } &&
    releaseKeyStore?.isFile == true

android {
    namespace = "com.maqwati.qat_link"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.maqwati.qat_link"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningConfigured) {
            create("release") {
                storeFile = releaseKeyStore
                storePassword = releaseSigningProperties.getProperty("storePassword")
                keyAlias = releaseSigningProperties.getProperty("keyAlias")
                keyPassword = releaseSigningProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            if (releaseSigningConfigured) {
                signingConfig = signingConfigs.getByName("release")
            }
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

// Inspect the resolved task graph so generic tasks such as "assemble" cannot
// produce an unsigned release by bypassing an assembleRelease-only check.
gradle.taskGraph.whenReady {
    val buildsReleaseArtifact = allTasks.any {
        it.project == project &&
            Regex("^(assemble|bundle|package).*Release$|^sign.*Release.*$").matches(it.name)
    }
    if (buildsReleaseArtifact && !releaseSigningConfigured) {
        throw GradleException(
            "RELEASE_SIGNING_NOT_CONFIGURED: configure a private android/key.properties " +
                "with storeFile, storePassword, keyAlias and keyPassword; debug signing is not allowed for release."
        )
    }
}
