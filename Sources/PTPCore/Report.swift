// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

public struct PTPContact: Sendable, Equatable, Identifiable {
    public let id: UInt8
    /// Millimetres, origin top-left of the touchpad.
    public let xMM: Double
    public let yMM: Double
    public let tip: Bool
    public let confidence: Bool

    public init(id: UInt8, xMM: Double, yMM: Double, tip: Bool, confidence: Bool) {
        self.id = id
        self.xMM = xMM
        self.yMM = yMM
        self.tip = tip
        self.confidence = confidence
    }
}

public struct PTPFrame: Sendable, Equatable {
    public let contacts: [PTPContact]
    public let scanTime100us: UInt16
    public let button: Bool

    public init(contacts: [PTPContact], scanTime100us: UInt16, button: Bool) {
        self.contacts = contacts
        self.scanTime100us = scanTime100us
        self.button = button
    }
}

public enum PTPReportDecoder {
    /// Decode a report buffer whose first byte is the report ID.
    public static func decode(_ report: [UInt8], layout: PTPLayout) -> PTPFrame? {
        guard report.count >= layout.totalPayloadBytes,
              report[0] == layout.reportID else { return nil }

        let n = min(Int(report[layout.contactCountOffset]), layout.contactSlots)
        var contacts: [PTPContact] = []
        contacts.reserveCapacity(n)

        for i in 0 ..< n {
            let off = layout.fingersOffset + i * layout.bytesPerContact
            guard off + layout.bytesPerContact <= report.count else { break }
            let flags = report[off]
            let id = report[off + 1]
            let x = UInt16(report[off + 2]) | (UInt16(report[off + 3]) << 8)
            let y = UInt16(report[off + 4]) | (UInt16(report[off + 5]) << 8)
            contacts.append(PTPContact(
                id: id,
                xMM: Double(x) * layout.mmPerPX_X,
                yMM: Double(y) * layout.mmPerPX_Y,
                tip: (flags & 0x02) != 0,
                confidence: (flags & 0x01) != 0
            ))
        }

        let scanHi = UInt16(report[layout.scanTimeOffset + 1])
        let scan = UInt16(report[layout.scanTimeOffset]) | (scanHi << 8)
        let button = (report[layout.buttonOffset] & (1 << layout.buttonBit)) != 0
        return PTPFrame(contacts: contacts, scanTime100us: scan, button: button)
    }
}
