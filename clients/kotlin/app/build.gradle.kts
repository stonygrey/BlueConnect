// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
//
// The Android client. Android 14 (API 34) to Android 17 (API 37): the four
// supported versions, so the GATT code uses only the API 33 overloads and the
// manifest carries only the Android 12 Bluetooth permissions.

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.stonygrey.zaffre"
    compileSdk = 37

    defaultConfig {
        applicationId = "com.stonygrey.zaffre.kotlin"
        minSdk = 34
        targetSdk = 37
        versionCode = 1
        versionName = "3.0.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildFeatures {
        compose = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    packaging {
        resources.excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
    }

    sourceSets {
        getByName("main") {
            // lib/generate writes the protobuf code here from proto/application.proto.
            java.srcDir("src/generated/java")
            kotlin.srcDir("src/generated/kotlin")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":blueconnect-android"))
    implementation(libs.coroutines.android)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons.core)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.activity.compose)
    implementation(libs.security.crypto)
    implementation(libs.code.scanner)
    // Nordic's MCUmgr client, for the firmware update sequence. Its frames go
    // through NoiseMcuMgrTransport, not its own Bluetooth transport.
    implementation(libs.mcumgr.core)
    testImplementation(libs.junit)
    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation(libs.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.espresso.core)
    debugImplementation(libs.compose.ui.test.manifest)
}
