pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")

// The blueconnect_native plugin runs the Kotlin client's BLE backend. The
// module has no published version, so the plugin names it by coordinate and
// this build takes it from clients/kotlin.
includeBuild("../../../kotlin") {
    dependencySubstitution {
        substitute(module("com.stonygrey.blueconnect:blueconnect-android")).using(project(":blueconnect-android"))
    }
}
