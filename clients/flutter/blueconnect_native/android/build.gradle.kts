// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

group = "com.stonygrey.blueconnect_native"
version = "0.1.0"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.1.0")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "com.stonygrey.blueconnect_native"

    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }

    defaultConfig {
        minSdk = 34
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // AndroidScanner and AndroidPeripheral, the backend of the Kotlin client.
    // The module is in clients/kotlin and has no published version. The app's
    // settings.gradle.kts includes clients/kotlin as a composite build and
    // substitutes the module's project for this coordinate.
    implementation("com.stonygrey.blueconnect:blueconnect-android")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
}
