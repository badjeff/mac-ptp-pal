// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

/// Converts the device's wrapping 100 µs Scan Time counter into a host
/// timestamp whose deltas follow the device's scan cadence rather than
/// HID delivery jitter. The fastest delivery in a window anchors the
/// stream, so a delayed report never pushes event time forward.
public final class ScanClock: Sendable {
    private struct State {
        var totalTicks: UInt64 = 0
        var previousRaw: UInt16 = 0
        var lastHost: Timestamp?
        var offsets: [Int64] = []
    }

    private static let window = 128
    private static let resetGap: TimeInterval = 4.0

    private let storage: StateLock

    private final class StateLock: @unchecked Sendable {
        let lock = NSLock()
        var state = State()
    }

    public init() { storage = StateLock() }

    /// Host-aligned timestamp for one report. Call on the HID callback.
    public func observe(raw: UInt16, hostNow: Timestamp) -> Timestamp {
        storage.lock.lock()
        defer { storage.lock.unlock() }
        var s = storage.state

        let needsNewSession = s.lastHost.map { hostNow.durationSince($0) > Self.resetGap } ?? true
        if needsNewSession {
            s.totalTicks = UInt64(raw)
            s.offsets.removeAll(keepingCapacity: true)
        } else {
            s.totalTicks &+= UInt64(raw &- s.previousRaw)
        }
        s.previousRaw = raw
        s.lastHost = hostNow

        let scanNanos = s.totalTicks &* 100_000
        let offset = Int64(hostNow.nanoseconds) - Int64(scanNanos)
        s.offsets.append(offset)
        if s.offsets.count > Self.window { s.offsets.removeFirst(s.offsets.count - Self.window) }
        let best = s.offsets.min() ?? offset
        let aligned = Timestamp(nanoseconds: UInt64(max(0, Int64(scanNanos) + best)))
        storage.state = s
        return aligned
    }

    public func reset() {
        storage.lock.lock()
        storage.state = State()
        storage.lock.unlock()
    }
}
