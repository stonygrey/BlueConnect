// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import BlueConnect
import Foundation
import SwiftCBOR
@preconcurrency import iOSMcuManagerLibrary

/// One value a command takes. The command page shows a field for it.
struct McuMgrParameter: Sendable {
    enum Kind: Sendable {
        /// Text, passed as it is typed.
        case text
        /// Bytes, typed in hexadecimal.
        case hex
    }

    let name: String
    let description: String
    var kind: Kind = .text
    var optional = false
}

/// What a command returned: a line of text or a table.
struct McuMgrReport: Sendable {
    var text: String?
    var columns: [String]?
    var rows: [[String]]?
}

/// One MCUmgr command a user can run against the device. `run` sends the
/// command through Nordic's library. `groupId` is the MCUmgr group number,
/// which is compared with the groups the device lists.
struct McuMgrCommand: Identifiable {
    let groupId: Int
    let group: String
    let name: String
    let description: String
    var parameters: [McuMgrParameter] = []
    let run: @MainActor (NoiseMcuMgrTransport, [String: String]) async throws -> McuMgrReport

    var id: String { "\(group) \(name)" }
}

/// An error a device returned in a reply, or a reply that could not be used.
enum McuMgrFailure: Error {
    /// One of MCUmgr's general codes.
    case code(UInt64)
    /// A code that a command group defines, with the library's text for it.
    case group(UInt64, String)
    case noReply
    case input(String)
}

/// The MCUmgr commands the app can run: the OS and image groups, and the list
/// of groups from the enumeration group. The firmware serves no other group.
@MainActor
enum McuMgrCommands {
    static let enumerationGroup = 10

    private static let hash = McuMgrParameter(
        name: "hash", description: "The image's hash, as the image list prints it.", kind: .hex)

    static let all: [McuMgrCommand] = [
        McuMgrCommand(
            groupId: 0, group: "os", name: "echo", description: "Sends text and shows what the device returns.",
            parameters: [McuMgrParameter(name: "text", description: "The text to send.")]
        ) { transport, arguments in
            McuMgrReport(text: try await echo(arguments["text"] ?? "", transport: transport))
        },
        McuMgrCommand(
            groupId: 0, group: "os", name: "info",
            description: "Shows the kernel, the board, the bootloader, and the MCUmgr buffers.", run: { transport, _ in try await information(transport) }),
        McuMgrCommand(groupId: 0, group: "os", name: "tasks", description: "Lists the device's threads.") { transport, _ in
            let manager = DefaultManager(transport: transport)
            // The library reads a priority as an unsigned number, and Zephyr's
            // priorities go below zero, so the reply's own values are read.
            let rows = try await request(manager, { manager.taskStats(callback: $0) }) { response in
                entries(response.payload?["tasks"]).map { name, task in
                    [name, text(task["prio"]), text(task["state"]), text(task["stkuse"]), text(task["stksiz"])]
                }
            }
            return McuMgrReport(columns: ["Thread", "Priority", "State", "Stack used", "Stack size"], rows: rows)
        },
        McuMgrCommand(groupId: 0, group: "os", name: "memory", description: "Lists the device's heaps.") { transport, _ in
            let manager = DefaultManager(transport: transport)
            // Zephyr returns the heaps in a map named "tasks", where the
            // library looks for "mpools", so the reply's own values are read.
            // Each heap is named by its index. The block size is 1 byte, and
            // Zephyr leaves it out unless it was built to send it.
            let rows = try await request(manager, { manager.memoryPoolStats(callback: $0) }) { response in
                entries(response.payload?["tasks"]).map { name, pool in
                    let size = number(pool["blksiz"]) ?? 1
                    return [name] + ["nblks", "nfree", "min"].map { key in number(pool[key]).map { String($0 * size) } ?? "" }
                }
            }
            return McuMgrReport(columns: ["Heap", "Bytes", "Free", "Least free"], rows: rows)
        },
        McuMgrCommand(groupId: 0, group: "os", name: "time", description: "Shows the device's date and time.") { transport, _ in
            let manager = DefaultManager(transport: transport)
            return McuMgrReport(text: try await request(manager, { manager.readDatetime(callback: $0) }) { $0.datetime ?? "" })
        },
        McuMgrCommand(groupId: 0, group: "os", name: "set-time", description: "Sets the device's date and time to this device's.") { transport, _ in
            let manager = DefaultManager(transport: transport)
            try await request(manager, { manager.writeDatetime(callback: $0) }) { _ in }
            return McuMgrReport(text: "The time is set.")
        },
        McuMgrCommand(groupId: 0, group: "os", name: "reset", description: "Resets the device.") { transport, _ in
            let manager = DefaultManager(transport: transport)
            try await request(manager, { manager.reset(callback: $0) }) { _ in }
            return McuMgrReport(text: "The device acknowledged the reset.")
        },

        McuMgrCommand(groupId: 1, group: "image", name: "list", description: "Lists the images in the device's slots.") { transport, _ in
            let manager = ImageManager(transport: transport)
            return try await request(manager, { manager.list(callback: $0) }, slots)
        },
        McuMgrCommand(
            groupId: 1, group: "image", name: "test", description: "Marks an image to be started once, on trial, at the next reset.",
            parameters: [hash]
        ) { transport, arguments in
            let manager = ImageManager(transport: transport)
            let hash = try bytes(arguments["hash"] ?? "")
            return try await request(manager, { manager.test(hash: hash, callback: $0) }, slots)
        },
        McuMgrCommand(
            groupId: 1, group: "image", name: "confirm",
            description: "Confirms an image, so that MCUboot keeps it. With no hash, the running image is confirmed.",
            parameters: [McuMgrParameter(name: hash.name, description: hash.description, kind: .hex, optional: true)]
        ) { transport, arguments in
            let manager = ImageManager(transport: transport)
            let hash = try arguments["hash"].map(bytes)
            return try await request(manager, { manager.confirm(hash: hash, callback: $0) }, slots)
        },
        McuMgrCommand(groupId: 1, group: "image", name: "erase", description: "Erases the slot an upload goes to.") { transport, _ in
            let manager = ImageManager(transport: transport)
            try await request(manager, { manager.erase(callback: $0) }) { _ in }
            return McuMgrReport(text: "The slot is erased.")
        },
        McuMgrCommand(groupId: 1, group: "image", name: "slots", description: "Shows the size of each slot.") { transport, _ in
            let manager = ImageManager(transport: transport)
            let rows = try await request(manager, { manager.slotInfo(callback: $0) }) { response in
                (response.images ?? []).flatMap { image in
                    (image.slots ?? []).map { [text(image.image), text($0.slot), text($0.size)] }
                }
            }
            return McuMgrReport(columns: ["Image", "Slot", "Bytes"], rows: rows)
        },

        McuMgrCommand(groupId: enumerationGroup, group: "device", name: "groups", description: "Lists the command groups the device has.") { transport, _ in
            McuMgrReport(columns: ["Group", "Name"], rows: try await groups(transport).map { [String($0), groupName($0)] })
        },
    ]

    /// The numbers of the groups the device serves; nil when the device has
    /// no enumeration group to ask.
    static func servedGroups(_ transport: NoiseMcuMgrTransport) async throws -> [Int]? {
        do {
            return try await groups(transport)
        } catch McuMgrFailure.code(8) {
            return nil
        }
    }

    /// The sentence shown for a failed command. MCUmgr's general codes are
    /// the values of `enum mcumgr_err_t` in Zephyr's
    /// `mgmt/mcumgr/mgmt/mgmt_defines.h`.
    static func describeFailure(_ error: any Error) -> String {
        switch error {
        case McuMgrFailure.code(let code): sentence(code)
        case McuMgrFailure.group(let group, let text):
            text.isEmpty ? "The device's \(groupName(Int(group))) group returned an error." : text
        case McuMgrFailure.noReply: "The device's reply could not be read."
        case McuMgrFailure.input(let text): text
        case McuMgrError.returnCode(let code): sentence(code.rawValue)
        case let error as BlueConnectError: error.description
        case let error as CommandError: error.description
        default: error.localizedDescription
        }
    }

    private static func sentence(_ code: UInt64) -> String {
        switch code {
        case 1: "The device reported an error and gave no reason."
        case 2: "The device does not have the memory to run this command."
        case 3: "The device refused a value that was sent to it."
        case 4: "The device gave up waiting while it ran this command."
        case 5: "The device has nothing with that name."
        case 6: "The device is not in a state to run this command."
        case 7: "The reply does not fit in the device's MCUmgr buffer."
        case 8: "The device's firmware does not serve this command."
        case 9: "The device received a request that was damaged."
        case 10: "The device is busy with another request."
        case 11: "The device refused access."
        case 12: "The device's MCUmgr protocol is older than this app's."
        case 13: "The device's MCUmgr protocol is newer than this app's."
        default: "The device returned error \(code)."
        }
    }

    private static func information(_ transport: NoiseMcuMgrTransport) async throws -> McuMgrReport {
        let manager = DefaultManager(transport: transport)
        var rows = [["System", try await request(manager, { manager.applicationInfo(format: [.all], callback: $0) }) { $0.response ?? "" }]]
        // A device may have been built without either of these commands.
        do {
            let name = try await request(manager, { manager.bootloaderInfo(query: .name, callback: $0) }) { $0.bootloader?.description ?? "" }
            let mode = try await request(manager, { manager.bootloaderInfo(query: .mode, callback: $0) }) {
                "mode \($0.mode.map { String($0.rawValue) } ?? "unknown"), downgrade prevention \($0.noDowngrade == true ? "on" : "off")"
            }
            rows.append(["Bootloader", "\(name), \(mode)"])
        } catch is McuMgrFailure {
        }
        do {
            rows.append([
                "MCUmgr buffers",
                try await request(manager, { manager.params(callback: $0) }) { "\(text($0.bufferCount)) of \(text($0.bufferSize)) bytes" },
            ])
        } catch is McuMgrFailure {
        }
        return McuMgrReport(columns: ["Item", "Value"], rows: rows)
    }

    private static func slots(_ response: McuMgrImageStateResponse) -> McuMgrReport {
        McuMgrReport(
            columns: ["Image", "Slot", "Version", "State", "Hash"],
            rows: (response.images ?? []).map { slot in
                let state = [
                    slot.active ? "running" : nil, slot.confirmed ? "confirmed" : nil, slot.pending ? "pending" : nil,
                    slot.permanent ? "permanent" : nil,
                ].compactMap { $0 }.joined(separator: ", ")
                return [
                    String(slot.image), String(slot.slot), slot.version ?? "", state,
                    slot.hash.map { String(format: "%02x", $0) }.joined(),
                ]
            })
    }

    /// MCUmgr's enumeration group, which Nordic's library has no manager for.
    /// The list command returns the number of every group the device serves.
    private static func groups(_ transport: NoiseMcuMgrTransport) async throws -> [Int] {
        let packet = McuManager.buildPacket(
            scheme: .ble, version: .SMPv2, op: .read, flags: 0, group: UInt16(enumerationGroup), sequenceNumber: 0,
            commandId: EnumerationCommand.list, payload: nil)
        return try await withCheckedThrowingContinuation { (reply: CheckedContinuation<[Int], any Error>) in
            transport.send(data: packet, timeout: 10, autoRetry: false) { (response: GroupsResponse?, error: (any Error)?) in
                reply.resume(with: Result { try checked(response, error).groups })
            }
        }
    }

    private enum EnumerationCommand: UInt8 {
        case list = 1
    }

    private static func groupName(_ id: Int) -> String {
        switch id {
        case 0: "os"
        case 1: "image"
        case 2: "stat"
        case 3: "settings"
        case 8: "fs"
        case 9: "shell"
        case enumerationGroup: "enumeration"
        case 63: "zephyr"
        default: "group \(id)"
        }
    }

    /// The entries of a map in a reply whose keys are names and whose values
    /// are maps, by name.
    private static func entries(_ value: CBOR?) -> [(String, CBOR)] {
        guard case let CBOR.map(map)? = value else { return [] }
        return map.compactMap { key, value -> (String, CBOR)? in
            guard case let CBOR.utf8String(name) = key, case CBOR.map = value else { return nil }
            return (name, value)
        }.sorted { $0.0 < $1.0 }
    }

    private static func number(_ value: CBOR?) -> Int64? {
        switch value {
        case .unsignedInt(let number)?: Int64(number)
        case .negativeInt(let number)?: -1 - Int64(number)
        default: nil
        }
    }

    private static func text(_ value: CBOR?) -> String {
        number(value).map { String($0) } ?? ""
    }

    private static func text(_ value: UInt64?) -> String {
        value.map { String($0) } ?? ""
    }

    private static func bytes(_ hex: String) throws -> [UInt8] {
        let digits = Array(hex.filter { $0 != " " })
        guard digits.count % 2 == 0, digits.allSatisfy(\.isHexDigit) else {
            throw McuMgrFailure.input("The hash is not hexadecimal.")
        }
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16) ?? 0 }
    }

    /// Calls one of the library's commands and waits for its reply. The
    /// library's async forms run off the main actor, where the transport must
    /// not be called, so the callback form is used. `manager` is held until
    /// the reply arrives, because the library keeps only a weak reference to
    /// it. `map` reads the reply into a value that can leave the callback.
    @discardableResult
    /// Sends os echo with `text` and returns the text of the reply. The soak
    /// test sends it too.
    static func echo(_ text: String, transport: NoiseMcuMgrTransport) async throws -> String {
        let manager = DefaultManager(transport: transport)
        return try await request(manager, { manager.echo(text, callback: $0) }) { $0.response ?? "" }
    }

    private static func request<T: McuMgrResponse, R: Sendable>(
        _ manager: McuManager, _ send: (@escaping McuMgrCallback<T>) -> Void, _ map: @escaping (T) throws -> R
    ) async throws -> R {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<R, any Error>) in
            send { [manager] response, error in
                _ = manager
                reply.resume(with: Result { try map(checked(response, error)) })
            }
        }
    }

    /// The reply, or the error it carries.
    private static func checked<T: McuMgrResponse>(_ response: T?, _ error: (any Error)?) throws -> T {
        if let error {
            throw error
        }
        guard let response else {
            throw McuMgrFailure.noReply
        }
        if case .failure(let failure) = response.result {
            switch failure {
            case .returnCode(let code): throw McuMgrFailure.code(code.rawValue)
            case .groupCode(let code): throw McuMgrFailure.group(code.group, code.groupError()?.errorDescription ?? "")
            }
        }
        return response
    }
}

/// The reply to the enumeration group's list command.
final class GroupsResponse: McuMgrResponse {
    private(set) var groups: [Int] = []

    required init(cbor: CBOR?) throws {
        try super.init(cbor: cbor)
        if case let CBOR.array(items)? = cbor?["groups"] {
            groups = items.compactMap {
                if case let CBOR.unsignedInt(group) = $0 { Int(group) } else { nil }
            }
        }
    }
}
