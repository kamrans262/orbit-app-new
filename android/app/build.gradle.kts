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
// Custom release signing is optional for local builds.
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
// Keep production signing secrets local. CI can continue using the existing
// ORBIT_ANDROID_* environment variables; developers can use android/key.properties.
val orbitSigningProperties = Properties()
val orbitSigningLocal = rootProject.file("key.properties")
if (orbitSigningLocal.isFile) {
    orbitSigningLocal.inputStream().use { orbitSigningProperties.load(it) }
}
fun orbitSigningValue(envName: String, propertyName: String): String? =
    System.getenv(envName)?.takeIf { it.isNotBlank() }
        ?: orbitSigningProperties.getProperty(propertyName)?.takeIf { it.isNotBlank() }

val orbitStoreFromEnv = System.getenv("ORBIT_ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val orbitStore = orbitSigningValue("ORBIT_ANDROID_KEYSTORE_PATH", "storeFile")
val orbitStorePass = orbitSigningValue("ORBIT_ANDROID_KEYSTORE_PASSWORD", "storePassword")
val orbitKeyAlias = orbitSigningValue("ORBIT_ANDROID_KEY_ALIAS", "keyAlias")
val orbitKeyPass = orbitSigningValue("ORBIT_ANDROID_KEY_PASSWORD", "keyPassword")
// Preserve existing environment path resolution. Local property paths are
// relative to android/ (or may be absolute).
val orbitStoreFile = orbitStore?.let {
    if (orbitStoreFromEnv != null) file(it) else rootProject.file(it)
}
val orbitMissingSigning = listOf(
    "ORBIT_ANDROID_KEYSTORE_PATH (storeFile)" to orbitStore,
    "ORBIT_ANDROID_KEYSTORE_PASSWORD (storePassword)" to orbitStorePass,
    "ORBIT_ANDROID_KEY_ALIAS (keyAlias)" to orbitKeyAlias,
    "ORBIT_ANDROID_KEY_PASSWORD (keyPassword)" to orbitKeyPass
).filter { it.second.isNullOrBlank() }.map { it.first }
val orbitHasSigning = orbitMissingSigning.isEmpty()
val orbitSigningRequested = orbitMissingSigning.size < 4

dependencies {
    implementation("com.android.billingclient:billing:8.0.0")
    testImplementation("junit:junit:4.13.2")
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
            // Match Flutter’s default local release workflow when no custom key is configured.
            signingConfig = signingConfigs.getByName(if (orbitHasSigning) "orbitRelease" else "debug")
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

// Custom signing is optional. If explicitly configured, reject incomplete or
// invalid settings rather than silently substituting a different signing key.
val orbitReleaseSigningIssues = buildList {
    if (orbitAndroidId != "com.orbit.orbit_app") {
        add("Set ORBIT_ANDROID_APPLICATION_ID to com.orbit.orbit_app (or unset it).")
    }
    if (orbitSigningRequested && orbitMissingSigning.isNotEmpty()) {
        add("Missing signing settings: " + orbitMissingSigning.joinToString(", "))
    }
    if (orbitStoreFile != null && !orbitStoreFile.isFile) {
        add("The configured keystore file does not exist.")
    }
}
tasks.matching {
    it.name in listOf("preReleaseBuild", "validateSigningRelease", "assembleRelease", "bundleRelease", "packageRelease")
}.configureEach {
    doFirst {
        if (orbitReleaseSigningIssues.isNotEmpty()) {
            throw org.gradle.api.GradleException(
                "Orbit release blocked:\n" + orbitReleaseSigningIssues.joinToString("\n") +
                "\nFor local release builds, leave custom signing settings unset. " +
                "For custom signing, configure ORBIT_ANDROID_* or android/key.properties. Never commit signing credentials."
            )
        }
    }
}
