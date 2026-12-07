// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import Foundation

/// The scan cache every backend shares: the last advertisement per device, the
/// identity keys, the event streams, the devices with a connect in progress
/// (which do not expire), and the 5 s expiry sweep. A lock guards it, because
/// backends read it from a platform callback and the app reads it from the main
/// thread.
///
/// Each entry also counts its packets, times the gaps between its
/// advertising events, and counts the platform ids it has been seen at. An entry that expires or is
/// removed starts again from zero.
public final class AdvertisementRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: Advertisement] = [:]
    private var connections: Set<String> = []
    /// The device id last recognized at each platform id.
    private var resolved: [String: String] = [:]
    private var keys: [IdentityKey] = []
    private var subscribers: [UUID: AsyncStream<ScanEvent>.Continuation] = [:]
    private var expiry: Task<Void, Never>?
    private let rssiLimits: (minDbm: Int, maxDbm: Int)
    private let clock: @Sendable () -> Date
    /// The packet timing and the platform ids of each entry, by entry id.
    private var tracking: [String: Tracking] = [:]

    /// The number of recent gaps between advertising events that
    /// `Advertisement.interval` is worked out from.
    public static let intervalWindow = 32

    /// The shortest advertising interval that Bluetooth LE allows. A packet
    /// received sooner than this after the start of an advertising event is
    /// part of that event.
    static let sameEvent: TimeInterval = 0.020

    private struct Tracking {
        var gaps: [TimeInterval] = []
        var platformIds: Set<String> = []
        /// When the first packet of the entry's last advertising event was received.
        var eventStart: Date?
    }

    /// `rssiLimits` are exclusive bounds; samples outside them are ignored.
    /// `clock` gives the time of each packet. Tests pass their own, so that
    /// the intervals are known.
    public init(rssiLimits: (minDbm: Int, maxDbm: Int), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.rssiLimits = rssiLimits
        self.clock = clock
        expiry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.expireStaleEntries()
            }
        }
    }

    deinit {
        expiry?.cancel()
    }

    public var peripherals: [Advertisement] {
        lock.lock()
        defer { lock.unlock() }
        return Array(cache.values)
    }

    public func events() -> AsyncStream<ScanEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<ScanEvent>.makeStream()
        continuation.onTermination = { [weak self] _ in
            self?.removeSubscriber(id)
        }
        lock.lock()
        subscribers[id] = continuation
        lock.unlock()
        return stream
    }

    public var identityKeys: [IdentityKey] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return keys
        }
        set {
            lock.lock()
            keys = newValue
            lock.unlock()
        }
    }

    /// The device's latest advertisement, or nil when it is not in the cache.
    public func current(_ id: String) -> Advertisement? {
        lock.lock()
        defer { lock.unlock() }
        return cache[id]
    }

    public func lastSeen(_ id: String) -> Date? {
        current(id)?.timestamp
    }

    /// Waits until the device has advertised at or after `since`. Returns
    /// false when it has not done so within `timeout`.
    public func seenSince(_ id: String, _ since: Date, timeout: Duration) async -> Bool {
        // The stream is opened before the cache is read, so a packet that
        // arrives between the two is not missed.
        let stream = events()
        if let seen = lastSeen(id), seen >= since {
            return true
        }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await event in stream where event.type != .expired && event.advertisement.id == id {
                    return true
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let heard = await group.next() ?? false
            group.cancelAll()
            return heard
        }
    }

    /// Waits until the device is heard at a platform id other than
    /// `platformId`, and returns that advertisement. A recognized device
    /// keeps its id when it changes address, so a caller that is connecting
    /// to `platformId` learns here that the device has left it. A device that
    /// changed address before the call is returned from the cache. Returns
    /// nil when the calling task is cancelled first.
    public func heardAtAnotherAddress(_ id: String, platformId: String) async -> Advertisement? {
        // The stream is opened before the cache is read, so a packet that
        // arrives between the two is not missed.
        let stream = events()
        if let cached = current(id), cached.platformId != platformId {
            return cached
        }
        for await event in stream
        where event.type != .expired && event.advertisement.id == id && event.advertisement.platformId != platformId {
            return event.advertisement
        }
        return nil
    }

    /// Works out the `Advertisement.id` for a packet the platform reported
    /// under `platformId`. A backend calls this first and keys everything else
    /// by the result.
    ///
    /// A packet whose tokens match one of `identityKeys` gets that key's device
    /// id, which is remembered for the platform id. A packet without tokens
    /// gets the id remembered for its platform id.
    ///
    /// A new or cleared registration changes the keys, so the answer can change. The
    /// entry under the old answer is then removed, so the device is not listed
    /// twice.
    public func identify(platformId: String, state: AdvertisedState?) -> String {
        lock.lock()
        let known = resolved[platformId]
        guard let state else {
            lock.unlock()
            return known ?? platformId
        }
        let id = keys.first { $0.matches(state.identityTokens) }?.deviceId
        if id == known {
            lock.unlock()
            return id ?? platformId
        }
        resolved[platformId] = id
        // The entry under the old answer belongs to this platform id only if
        // the device was last seen there. A recognized device that has since
        // been seen at another address keeps its entry.
        let stale = known ?? platformId
        var removed: Advertisement?
        if let entry = cache[stale], entry.platformId == platformId {
            cache[stale] = nil
            tracking[stale] = nil
            removed = entry
        }
        let subscribers = Array(self.subscribers.values)
        lock.unlock()
        if let removed {
            let event = ScanEvent(type: .expired, advertisement: removed)
            for subscriber in subscribers {
                subscriber.yield(event)
            }
        }
        return id ?? platformId
    }

    /// Merges one packet into the entry for `id`, which `identify` returned
    /// for it. `state` is nil for a packet without the Stony Grey
    /// manufacturer data, and the entry then keeps its status and tokens.
    /// `details` is nil for a backend that reports nothing more, and the
    /// entry then keeps the details of the last packet that had them.
    public func observe(
        id: String, platformId: String, localName: String, isConnectable: Bool, state: AdvertisedState?, dbm: Int,
        details: PacketDetails? = nil
    ) {
        let now = clock()
        lock.lock()
        let previous = cache[id]
        var track = previous == nil ? Tracking() : tracking[id] ?? Tracking()
        // CoreBluetooth reports a scan response apart from its advertisement,
        // a millisecond or two later, and it is not a new advertising event.
        let eventStart = track.eventStart
        if eventStart.map({ now.timeIntervalSince($0) >= Self.sameEvent }) ?? true {
            if let eventStart {
                track.gaps.append(now.timeIntervalSince(eventStart))
                if track.gaps.count > Self.intervalWindow {
                    track.gaps.removeFirst(track.gaps.count - Self.intervalWindow)
                }
            }
            track.eventStart = now
        }
        track.platformIds.insert(platformId)
        tracking[id] = track
        let mergedState = state ?? previous?.state
        let tokens = state?.identityTokens ?? previous?.identityTokens ?? Data()
        let slotMatches = { (slot: Int) in
            self.keys.contains { $0.deviceId == id && $0.slot == slot && $0.matches(tokens) }
        }
        let addressSince = previous.flatMap { $0.platformId == platformId ? $0.addressSince : nil } ?? now
        let advertisement = Advertisement(
            id: id, platformId: platformId, localName: localName, isConnectable: isConnectable,
            isSecured: state?.isSecured ?? previous?.isSecured ?? false,
            model: state?.model ?? previous?.model ?? 0,
            identityTokens: tokens,
            rssi: previous.map { mergeRssi($0.rssi, dbm) } ?? Rssi(dbm), timestamp: now,
            state: mergedState, packetCount: (previous?.packetCount ?? 0) + 1,
            firstSeen: previous?.firstSeen ?? now, addressSince: addressSince,
            addressesSeen: track.platformIds.count, interval: Self.interval(track.gaps),
            lowTokenMatches: slotMatches(0), highTokenMatches: slotMatches(1),
            details: details ?? previous?.details)
        cache[id] = advertisement
        let subscribers = Array(self.subscribers.values)
        lock.unlock()
        let event = ScanEvent(type: previous == nil ? .added : .updated, advertisement: advertisement)
        for subscriber in subscribers {
            subscriber.yield(event)
        }
    }

    /// The median of the gaps shorter than 1.5 times a base gap, in whole
    /// milliseconds; nil when there are none. A scanner does not receive
    /// every advertising event, so some gaps span two or more intervals. The
    /// base gap is the gap one eighth of the way up the sorted gaps, so that
    /// a few gaps shorter than the interval do not set it.
    private static func interval(_ gaps: [TimeInterval]) -> Int? {
        guard !gaps.isEmpty else { return nil }
        let all = gaps.sorted()
        let base = all[all.count / 8]
        let sorted = all.filter { $0 < base * 1.5 }
        let middle = sorted.count / 2
        let seconds = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        return Int((seconds * 1000).rounded())
    }

    /// Marks a device as connecting or connected so that it is not expired
    /// while it has stopped advertising.
    public func register(_ id: String) {
        lock.lock()
        connections.insert(id)
        lock.unlock()
    }

    public func unregister(_ id: String) {
        lock.lock()
        connections.remove(id)
        lock.unlock()
    }

    /// Ends every subscriber's stream.
    public func finish() {
        expiry?.cancel()
        lock.lock()
        let subscribers = Array(self.subscribers.values)
        self.subscribers.removeAll()
        lock.unlock()
        for subscriber in subscribers {
            subscriber.finish()
        }
    }

    private func mergeRssi(_ previous: Rssi, _ dbm: Int) -> Rssi {
        dbm > rssiLimits.minDbm && dbm < rssiLimits.maxDbm
            ? Rssi(valueDbm: dbm, minDbm: min(previous.minDbm, dbm), maxDbm: max(previous.maxDbm, dbm))
            : previous
    }

    private func removeSubscriber(_ id: UUID) {
        lock.lock()
        subscribers[id] = nil
        lock.unlock()
    }

    private func expireStaleEntries() {
        let cutoff = clock().addingTimeInterval(-BlueConnectConstants.scannerExpiration.seconds)
        lock.lock()
        let expired = cache.values.filter { $0.timestamp < cutoff && !connections.contains($0.id) }
        for advertisement in expired {
            cache[advertisement.id] = nil
            tracking[advertisement.id] = nil
        }
        // A platform id is remembered only while its device was last seen
        // there. A recognized device leaves one behind at every address
        // change.
        resolved = resolved.filter { cache[$0.value]?.platformId == $0.key }
        let subscribers = Array(self.subscribers.values)
        lock.unlock()
        for advertisement in expired {
            let event = ScanEvent(type: .expired, advertisement: advertisement)
            for subscriber in subscribers {
                subscriber.yield(event)
            }
        }
    }
}

extension Duration {
    /// The duration in seconds, for `Date` arithmetic.
    public var seconds: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
