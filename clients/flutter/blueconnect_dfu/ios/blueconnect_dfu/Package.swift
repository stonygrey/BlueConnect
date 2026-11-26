// swift-tools-version: 5.9
// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import PackageDescription

let package = Package(
    name: "blueconnect_dfu",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .library(name: "blueconnect-dfu", targets: ["blueconnect_dfu"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // Nordic's MCUmgr client. Its frames go through DartTransport, not
        // its own Bluetooth transport.
        .package(url: "https://github.com/nordicsemi/IOS-nRF-Connect-Device-Manager", exact: "1.15.1"),
    ],
    targets: [
        .target(
            name: "blueconnect_dfu",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "iOSMcuManagerLibrary", package: "IOS-nRF-Connect-Device-Manager"),
            ]
        )
    ]
)
