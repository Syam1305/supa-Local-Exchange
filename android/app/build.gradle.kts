import java.io.File
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) {
        file.inputStream().use(::load)
    }
}

fun resolveConfigValue(propKey: String, vararg envKeys: String): String? {
    val propVal = keyProperties.getProperty(propKey)?.trim()
    if (!propVal.isNullOrEmpty()) return propVal
    for (envKey in envKeys) {
        val envVal = System.getenv(envKey)?.trim()
        if (!envVal.isNullOrEmpty()) return envVal
    }
    return null
}

val debugMapsApiKey: String =
    resolveConfigValue("MAPS_API_KEY_DEBUG", "MAPS_API_KEY_DEBUG")
        ?: resolveConfigValue("MAPS_API_KEY", "MAPS_API_KEY")
        ?: ""
val releaseMapsApiKey: String =
    resolveConfigValue("MAPS_API_KEY_RELEASE", "MAPS_API_KEY_RELEASE")
        ?: resolveConfigValue("MAPS_API_KEY", "MAPS_API_KEY")
        ?: ""

val signingStoreFile = resolveConfigValue("storeFile", "ANDROID_KEYSTORE_PATH", "STORE_FILE")
val signingStorePassword = resolveConfigValue("storePassword", "ANDROID_KEYSTORE_PASSWORD", "STORE_PASSWORD")
val signingKeyAlias = resolveConfigValue("keyAlias", "ANDROID_KEY_ALIAS", "KEY_ALIAS")
val signingKeyPassword = resolveConfigValue("keyPassword", "ANDROID_KEY_PASSWORD", "KEY_PASSWORD")

val resolvedKeystoreFile: File? = signingStoreFile?.let { path ->
    val direct = File(path)
    if (direct.isAbsolute) direct else rootProject.file(path)
}

val missingSigningFields = mutableListOf<String>().apply {
    if (signingStoreFile == null) add("storeFile / ANDROID_KEYSTORE_PATH")
    if (signingStorePassword == null) add("storePassword / ANDROID_KEYSTORE_PASSWORD")
    if (signingKeyAlias == null) add("keyAlias / ANDROID_KEY_ALIAS")
    if (signingKeyPassword == null) add("keyPassword / ANDROID_KEY_PASSWORD")
}

val releaseSigningFailureReason: String? = when {
    missingSigningFields.isNotEmpty() ->
        "Release signing credentials are missing (${missingSigningFields.joinToString(", ")}). " +
            "Provide a real production keystore in gitignored android/key.properties or supported environment variables. " +
            "Debug signing fallback is disabled for release builds."
    resolvedKeystoreFile == null || !resolvedKeystoreFile.isFile ->
        "Configured release keystore file does not exist. " +
            "Verify storeFile in gitignored android/key.properties or ANDROID_KEYSTORE_PATH."
    else -> null
}

android {
    namespace = "com.localexchange.local_exchange"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Established LocalExchange Android application ID (bound to Maps API restrictions and Play signing).
        applicationId = "com.localexchange.local_exchange"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["MAPS_API_KEY"] = debugMapsApiKey
    }

    signingConfigs {
        create("release") {
            if (releaseSigningFailureReason == null && resolvedKeystoreFile != null) {
                storeFile = resolvedKeystoreFile
                storePassword = signingStorePassword
                keyAlias = signingKeyAlias
                keyPassword = signingKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Require real production signing credentials (never fall back to debug keystore).
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            manifestPlaceholders["MAPS_API_KEY"] = releaseMapsApiKey
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

gradle.taskGraph.whenReady {
    val requiresReleaseSigning = allTasks.any { task ->
        val name = task.name
        name == "assembleRelease" ||
            name == "bundleRelease" ||
            name == "packageRelease" ||
            name == "packageReleaseBundle" ||
            name == "packageReleaseUniversalApk" ||
            name == "validateSigningRelease" ||
            name == "signReleaseApk" ||
            name == "signReleaseBundle"
    }
    if (requiresReleaseSigning && releaseSigningFailureReason != null) {
        throw GradleException(releaseSigningFailureReason)
    }
    if (requiresReleaseSigning && releaseMapsApiKey.isEmpty()) {
        throw GradleException(
            "Release Maps API key is missing. Configure MAPS_API_KEY_RELEASE or MAPS_API_KEY in gitignored android/key.properties or environment variables.",
        )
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
