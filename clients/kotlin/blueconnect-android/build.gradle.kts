// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT
//
// The Android backend of the protocol library: AndroidScanner and
// AndroidPeripheral over BluetoothLeScanner and BluetoothGatt. It is a module
// of its own so that the app and the Flutter plugin in
// clients/flutter/blueconnect_native build the same backend. Android 14
// (API 34) and later, so the GATT code uses only the API 33 overloads.

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
}

android {
    namespace = "com.stonygrey.blueconnect.android"
    compileSdk = 37

    defaultConfig {
        minSdk = 34
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    api(project(":blueconnect"))
}
