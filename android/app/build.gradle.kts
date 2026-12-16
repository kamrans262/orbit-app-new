import java.util.Properties

plugins {
    id("com.android.application")
    // AGP 9 is explicitly in legacy Kotlin mode (android.builtInKotlin=false).
    // Apply KGP before the Flutter Gradle Plugin; otherwise Kotlin sources and
    // the kotlin.compilerOptions extension are not consistently configured.
    id("com.google.gms.google-services")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Android Firebase registration uses com.orbit.orbit_app.
// Production releases still require independently verified signing credentials.
val orbitAndroidId = System.getenv("ORBIT_ANDROID_APPLICATION_ID")?.trim()
    ?.takeIf { it.matches(Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*){1,}$")) }
    ?: "com.orbit.orbit_app"
// Platform-key injection. Separate Android-restricted and iOS-restricted keys.
val orbitGoogleMapsProperties = Properties()
val orbitGoogleMapsLocal = rootProject.file("secrets.properties")
if (orbitGoogleMapsLocal.isFile) {
    orbitGoogleMapsLocal.inputStream().use { orbitGoogleMapsProperties.load(it) }
}
val orbitGoogleMapsAndroidKey = System.getenv("ORBIT_GOOGLE_MAPS_ANDROID_API_KEY")
    ?.trim()?.takeIf { it.isNotEmpty() }
    ?: orbitGoogleMapsProperties.getProperty("ORBIT_GOOGLE_MAPS_ANDROID_API_KEY")
        ?.trim()?.takeIf { it.isNotEmpty() }
    ?: "NO_GOOGLE_MAPS_ANDROID_KEY_CONFIGURED"
// Use the existing environment-based signing for CI, or the ignored
// android/key.properties file for local development. Never mix the two sources.
val orbitSigningNames = linkedMapOf(
    "ORBIT_ANDROID_KEYSTORE_PATH" to "storeFile",
    "ORBIT_ANDROID_KEYSTORE_PASSWORD" to "storePassword",
    "ORBIT_ANDROID_KEY_ALIAS" to "keyAlias",
    "ORBIT_ANDROID_KEY_PASSWORD" to "keyPassword"
)
val orbitUseEnvSigning = orbitSigningNames.keys.any { System.getenv(it) != null }
val orbitSigningProperties = Properties()
val orbitLocalSigningFile = rootProject.file("key.properties")
if (!orbitUseEnvSigning && orbitLocalSigningFile.isFile) {
    orbitLocalSigningFile.inputStream().use { orbitSigningProperties.load(it) }
}
val orbitSigningValues = orbitSigningNames.mapValues { (envName, propertyName) ->
    if (orbitUseEnvSigning) System.getenv(envName)
    else orbitSigningProperties.getProperty(propertyName)
}
val orbitStore = orbitSigningValues["ORBIT_ANDROID_KEYSTORE_PATH"]
val orbitStorePass = orbitSigningValues["ORBIT_ANDROID_KEYSTORE_PASSWORD"]
val orbitKeyAlias = orbitSigningValues["ORBIT_ANDROID_KEY_ALIAS"]
val orbitKeyPass = orbitSigningValues["ORBIT_ANDROID_KEY_PASSWORD"]
val orbitHasSigning = orbitSigningValues.values.all { !it.isNullOrBlank() }
val orbitStoreFile = orbitStore?.takeIf { it.isNotBlank() }?.let {
    if (orbitUseEnvSigning) file(it) else rootProject.file(it)
}

android {
    namespace = "com.example.orbit_ui"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = orbitAndroidId
        manifestPlaceholders["ORBIT_GOOGLE_MAPS_ANDROID_API_KEY"] = orbitGoogleMapsAndroidKey
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (orbitHasSigning) {
            create("orbitRelease") {
                storeFile = orbitStoreFile
                storePassword = orbitStorePass
                keyAlias = orbitKeyAlias
                keyPassword = orbitKeyPass
            }
        }
    }
    buildTypes {
        release {
            // Never sign a distributable Orbit release with debug credentials.
            signingConfig = if (orbitHasSigning) signingConfigs.getByName("orbitRelease") else null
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

// Validate before the main release build work, and retain the packaging guard.
// Never fall back to debug signing for a distributable release.
tasks.matching {
    it.name in listOf("preReleaseBuild", "assembleRelease", "bundleRelease", "packageRelease")
}.configureEach {
    doFirst {
        val problems = mutableListOf<String>()
        if (orbitAndroidId != "com.orbit.orbit_app") {
            problems.add("Android application ID must be com.orbit.orbit_app. Check ORBIT_ANDROID_APPLICATION_ID.")
        }
        val missing = orbitSigningValues.filterValues { it.isNullOrBlank() }.keys
        if (missing.isNotEmpty()) {
            problems.add("Missing signing settings: " + missing.joinToString(", "))
        }
        if (!orbitStore.isNullOrBlank() && orbitStoreFile?.isFile != true) {
            problems.add("The configured keystore file does not exist or is not a regular file.")
        }
        if (problems.isNotEmpty()) {
            val source = if (orbitUseEnvSigning) "environment variables" else "android/key.properties"
            throw org.gradle.api.GradleException(
                "Orbit release blocked (signing source: " + source + "):\n" +
                problems.joinToString("\n") +
                "\nUse the approved Orbit release keystore. See README.md for setup."
            )
        }
    }
}
