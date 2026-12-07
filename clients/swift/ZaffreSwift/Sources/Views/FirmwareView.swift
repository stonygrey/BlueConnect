// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import SwiftUI

/// The Firmware page: the firmware update section.
struct FirmwareView: View {
    var body: some View {
        List {
            UpdateSection()
        }
        .navigationTitle("Firmware")
    }
}
