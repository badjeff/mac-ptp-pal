// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

/// Nanoseconds on the same monotonic, sleep-paused time base that
/// `CGEventSetTimestamp` uses (`CLOCK_UPTIME_RAW` / `mach_absolute_time`).
public struct Timestamp: Sendable, Comparable {
    public let nanoseconds: UInt64

    public init(nanoseconds: UInt64) { self.nanoseconds = nanoseconds }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    public static func now() -> Timestamp {
        let t = mach_absolute_time()
        let tb = timebase
        let ns = (t / UInt64(tb.denom)) * UInt64(tb.numer)
            + (t % UInt64(tb.denom)) * UInt64(tb.numer) / UInt64(tb.denom)
        return Timestamp(nanoseconds: ns)
    }

    public static func < (lhs: Timestamp, rhs: Timestamp) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }

    public func durationSince(_ earlier: Timestamp) -> TimeInterval {
        guard nanoseconds >= earlier.nanoseconds else { return 0 }
        return Double(nanoseconds - earlier.nanoseconds) / 1_000_000_000.0
    }

    public func adding(_ seconds: TimeInterval) -> Timestamp {
        let delta = UInt64(max(0, seconds) * 1_000_000_000.0)
        return Timestamp(nanoseconds: nanoseconds &+ delta)
    }
}
