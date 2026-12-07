// swift-tools-version: 5.9
// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation
import PackageDescription

// Flutter adds this package to an app through a symbolic link in the app's
// ephemeral Packages/.packages folder, and SwiftPM resolves a relative path
// from the link. The path of the Swift client's package is therefore worked
// out from the manifest's real location: clients/swift/BlueConnect, four
// folders above this one.
let blueConnectPath = URL(fileURLWithPath: #filePath)
    .resolvingSymlinksInPath()
    .deletingLastPathComponent()
    .appendingPathComponent("../../../../swift/BlueConnect")
    .standardizedFileURL
    .path

let package = Package(
    name: "blueconnect_native",
    platforms: [
        // The floor of the BlueConnect package.
        .iOS("26.0"),
        .macOS("26.0"),
    ],
    products: [
        .library(name: "blueconnect-native", targets: ["blueconnect_native"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // CoreBluetoothScanner and CoreBluetoothPeripheral, the backend of
        // the Swift client.
        .package(name: "BlueConnect", path: blueConnectPath),
    ],
    targets: [
        .target(
            name: "blueconnect_native",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                // The torann Dart plugin builds a Swift module named
                // "torann" into the same products folder as the Torann
                // package's "Torann", and on a case-insensitive disk the two
                // module files are one path. The alias builds the Torann
                // package as BlueConnectTorann; BlueConnect's `import Torann`
                // compiles against it unchanged.
                .product(name: "BlueConnect", package: "BlueConnect", moduleAliases: ["Torann": "BlueConnectTorann"]),
                .product(name: "BlueConnectCoreBluetooth", package: "BlueConnect", moduleAliases: ["Torann": "BlueConnectTorann"]),
            ]
        )
    ]
)
