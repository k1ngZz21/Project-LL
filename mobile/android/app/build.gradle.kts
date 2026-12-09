import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. key.properties (storeFile, storePassword, keyAlias,
// keyPassword) is looked up in this order:
//   1. the path in the LEARNLITE_KEY_PROPERTIES environment variable,
//   2. %USERPROFILE%\.learnlite-signing\key.properties (created by
//      tool/create_release_keystore.ps1; outside OneDrive and git),
//   3. android/key.properties (git-ignored).
// Without one, a release build stops with an error: a debug-signed release
// APK cannot be installed over the real one without uninstalling it, which
// deletes the learner's progress on that phone. For a throwaway test build
// only, set LEARNLITE_ALLOW_DEBUG_SIGNED_RELEASE=true to sign with the debug
// key instead (a warning is printed).
val keystorePropertiesFile = listOfNotNull(
    System.getenv("LEARNLITE_KEY_PROPERTIES")?.let { file(it) },
    File(System.getProperty("user.home"), ".learnlite-signing/key.properties"),
    rootProject.file("key.properties"),
).firstOrNull { it.exists() } ?: rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}

android {
    namespace = "com.example.learnlite"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.innobytes.learnlite"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                if (gradle.startParameter.taskNames.any { it.contains("Release") }) {
                    if (System.getenv("LEARNLITE_ALLOW_DEBUG_SIGNED_RELEASE") != "true") {
                        throw GradleException(
                            "LearnLite: no release key.properties found " +
                                "(LEARNLITE_KEY_PROPERTIES, " +
                                "%USERPROFILE%\\.learnlite-signing\\key.properties or " +
                                "android/key.properties). Release builds must be signed " +
                                "with the release key. For a throwaway test build, set " +
                                "LEARNLITE_ALLOW_DEBUG_SIGNED_RELEASE=true.",
                        )
                    }
                    logger.warn(
                        "LearnLite: no release key.properties found; this release " +
                            "build is signed with the DEBUG key (testing only).",
                    )
                }
                signingConfigs.getByName("debug")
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
