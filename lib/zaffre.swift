#!/bin/bash
# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
#
# Builds and starts the Mac Catalyst build of the Swift client. The signing team
# comes from clients/swift/ZaffreSwift/Signing.local.xcconfig. The Xcode project
# is generated when it is missing or older than project.yml. The app is started
# with `open` so that macOS gives the Bluetooth and camera grants to the app.
set -euo pipefail
cd "$(dirname "$0")/../clients/swift/ZaffreSwift"

if [[ ! -f Signing.local.xcconfig ]]; then
    echo "clients/swift/ZaffreSwift/Signing.local.xcconfig is missing: copy Signing.local.xcconfig.example to it and set DEVELOPMENT_TEAM" >&2
    exit 1
fi
if [[ ! -f ZaffreSwift.xcodeproj/project.pbxproj || project.yml -nt ZaffreSwift.xcodeproj/project.pbxproj ]]; then
    xcodegen generate
fi
xcodebuild -project ZaffreSwift.xcodeproj -scheme ZaffreSwift \
    -destination 'platform=macOS,variant=Mac Catalyst' -configuration Debug -derivedDataPath build \
    -quiet build
open build/Build/Products/Debug-maccatalyst/ZaffreSwift.app
