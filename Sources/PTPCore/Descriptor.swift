// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

/// Geometry of a standard PTP touch report, extracted from a HID report
/// descriptor. Offsets are byte offsets into the buffer delivered by
/// `IOHIDDeviceRegisterInputReportCallback`, which includes the report ID
/// byte at offset 0.
public struct PTPLayout: Sendable, Equatable {
    public let reportID: UInt8
    public let contactSlots: Int
    public let bytesPerContact: Int
    public let fingersOffset: Int
    public let scanTimeOffset: Int
    public let contactCountOffset: Int
    public let buttonOffset: Int
    public let buttonBit: Int
    public let logicalXMax: Double
    public let logicalYMax: Double
    public let physicalXMaxMM: Double
    public let physicalYMaxMM: Double
    public let totalPayloadBytes: Int

    public var mmPerPX_X: Double { physicalXMaxMM / max(logicalXMax, 1) }
    public var mmPerPX_Y: Double { physicalYMaxMM / max(logicalYMax, 1) }

    public init(reportID: UInt8, contactSlots: Int, bytesPerContact: Int,
                fingersOffset: Int, scanTimeOffset: Int, contactCountOffset: Int,
                buttonOffset: Int, buttonBit: Int, logicalXMax: Double,
                logicalYMax: Double, physicalXMaxMM: Double, physicalYMaxMM: Double,
                totalPayloadBytes: Int) {
        self.reportID = reportID
        self.contactSlots = contactSlots
        self.bytesPerContact = bytesPerContact
        self.fingersOffset = fingersOffset
        self.scanTimeOffset = scanTimeOffset
        self.contactCountOffset = contactCountOffset
        self.buttonOffset = buttonOffset
        self.buttonBit = buttonBit
        self.logicalXMax = logicalXMax
        self.logicalYMax = logicalYMax
        self.physicalXMaxMM = physicalXMaxMM
        self.physicalYMaxMM = physicalYMaxMM
        self.totalPayloadBytes = totalPayloadBytes
    }
}

public enum DescriptorError: Error, CustomStringConvertible {
    case truncated
    case noTouchPadCollection
    case missingFingerFields
    case missingField(String)
    case badPhysicalUnit

    public var description: String {
        switch self {
        case .truncated: return "truncated HID report descriptor"
        case .noTouchPadCollection: return "no Digitizer/Touch Pad application collection"
        case .missingFingerFields: return "finger collection lacks tip/id/X/Y"
        case .missingField(let s): return "descriptor missing \(s)"
        case .badPhysicalUnit: return "descriptor missing Physical Max + Unit (cm/in) for X/Y"
        }
    }
}

/// Minimal HID report descriptor walker: enough to locate a PTP touch
/// report's contact array, scan time, contact count, button and the
/// physical geometry needed to convert device pixels to millimetres.
public struct HIDDescriptorParser {
    private let data: [UInt8]
    private var pos = 0

    private var usagePage: UInt16 = 0
    private var logicalMin: Int32 = 0
    private var logicalMax: Int32 = 0
    private var physicalMin: Int32 = 0
    private var physicalMax: Int32 = 0
    private var unit: UInt32 = 0
    private var unitExponent: Int32 = 0
    private var reportSize: UInt32 = 0
    private var reportCount: UInt32 = 0
    private var reportID: UInt8 = 0

    private var usages: [(page: UInt16, usage: UInt16)] = []
    private var usageMin: (page: UInt16, usage: UInt16)?
    private var usageMax: (page: UInt16, usage: UInt16)?

    private var collectionDepth = 0
    private var inTouchPad = false
    private var inFinger = false
    private var fingerStartBit: Int?
    private var fingerBlocks: [(start: Int, end: Int)] = []

    private var bitCursor: [UInt8: Int] = [:]
    private var touchReportID: UInt8?
    private var scanTimeBit: Int?
    private var contactCountBit: Int?
    private var buttonBits: [UInt8: Int] = [:]

    private var logicalXMax: Double?
    private var logicalYMax: Double?
    private var physicalXMaxMM: Double?
    private var physicalYMaxMM: Double?

    public init(_ bytes: [UInt8]) { data = bytes }

    public func parse() throws -> PTPLayout {
        var walker = self
        try walker.walk()
        return try walker.layout()
    }

    private mutating func cursor() -> Int {
        bitCursor[reportID, default: reportID == 0 ? 0 : 8]
    }

    private mutating func advance(_ bits: UInt32) {
        bitCursor[reportID, default: reportID == 0 ? 0 : 8] += Int(bits)
    }

    private mutating func walk() throws {
        while pos < data.count {
            let head = data[pos]
            pos += 1
            let sizeCode = Int(head & 0x03)
            let size = sizeCode == 3 ? 4 : sizeCode
            guard pos + size <= data.count else { throw DescriptorError.truncated }
            let bytes = Array(data[pos ..< pos + size])
            pos += size
            let type = Int((head >> 2) & 0x03)
            let tag = Int((head >> 4) & 0x0F)

            if type == 1 { // global
                switch tag {
                case 0: usagePage = UInt16(readUInt(bytes) & 0xFFFF)
                case 1: logicalMin = readSInt(bytes)
                case 2: logicalMax = readSInt(bytes)
                case 3: physicalMin = readSInt(bytes)
                case 4: physicalMax = readSInt(bytes)
                case 5: unitExponent = sign4(readUInt(bytes))
                case 6: unit = readUInt(bytes)
                case 7: reportSize = readUInt(bytes)
                case 8: reportID = UInt8(readUInt(bytes) & 0xFF)
                case 9: reportCount = readUInt(bytes)
                default: break
                }
                continue
            }
            if type == 2 { // local
                switch tag {
                case 0: usages.append((usagePage, UInt16(readUInt(bytes) & 0xFFFF)))
                case 1: usageMin = (usagePage, UInt16(readUInt(bytes) & 0xFFFF))
                case 2: usageMax = (usagePage, UInt16(readUInt(bytes) & 0xFFFF))
                default: break
                }
                continue
            }
            guard type == 0 else { continue } // main only

            switch tag {
            case 8: // Input — local usages reset after every main item
                try handleInput(bytes)
                usages.removeAll()
                usageMin = nil
                usageMax = nil
            case 10: // Collection
                collectionDepth += 1
                let kind = bytes.first ?? 0
                let primary = usages.last
                if collectionDepth == 1, let p = primary,
                   p.page == 0x0D, p.usage == 0x05, kind == 1 {
                    inTouchPad = true
                    touchReportID = reportID
                }
                if inTouchPad, let p = primary, p.page == 0x0D, p.usage == 0x22 {
                    inFinger = true
                    fingerStartBit = cursor()
                }
                usages.removeAll()
                usageMin = nil
                usageMax = nil
            case 12: // End Collection
                if inFinger {
                    if let start = fingerStartBit {
                        fingerBlocks.append((start, cursor()))
                    }
                    inFinger = false
                    fingerStartBit = nil
                }
                if collectionDepth == 1 { inTouchPad = false }
                collectionDepth = max(0, collectionDepth - 1)
                usages.removeAll()
                usageMin = nil
                usageMax = nil
            default:
                usages.removeAll()
                usageMin = nil
                usageMax = nil
            }
        }
    }

    private mutating func handleInput(_ bytes: [UInt8]) throws {
        let flags = readUInt(bytes)
        let isConstant = (flags & 0x01) != 0
        let start = cursor()
        let bits = Int(reportSize * reportCount)
        defer { advance(UInt32(bits)) }

        if inTouchPad { touchReportID = reportID }
        guard !isConstant else { return }

        let digitizerUsages = usages.filter { $0.page == 0x0D }.map(\.usage)
        let gdUsages = usages.filter { $0.page == 0x01 }.map(\.usage)

        if inTouchPad, inFinger {
            if digitizerUsages.contains(0x42) || digitizerUsages.contains(0x47) ||
                digitizerUsages.contains(0x51) || gdUsages.contains(0x30) ||
                gdUsages.contains(0x31) {
                if fingerStartBit == nil { fingerStartBit = start }
            }
        }

        if inTouchPad, digitizerUsages.contains(0x56) { scanTimeBit = start }
        if inTouchPad, digitizerUsages.contains(0x54) { contactCountBit = start }

        if inTouchPad, let lo = usageMin, let hi = usageMax,
           lo.page == 0x09, lo.usage <= 1, hi.usage >= 1 {
            buttonBits[reportID] = start + Int(reportSize) * Int(lo.usage - 1)
        } else if inTouchPad, usages.contains(where: { $0.page == 0x09 && $0.usage == 1 }) {
            buttonBits[reportID] = start
        }

        if gdUsages.contains(0x30) {
            if logicalXMax == nil { logicalXMax = Double(logicalMax) }
            if physicalXMaxMM == nil { physicalXMaxMM = physicalToMM(physicalMax, unit, unitExponent) }
        }
        if gdUsages.contains(0x31) {
            if logicalYMax == nil { logicalYMax = Double(logicalMax) }
            if physicalYMaxMM == nil { physicalYMaxMM = physicalToMM(physicalMax, unit, unitExponent) }
        }
    }

    private func layout() throws -> PTPLayout {
        guard let rid = touchReportID else { throw DescriptorError.noTouchPadCollection }
        guard let first = fingerBlocks.first else { throw DescriptorError.missingFingerFields }
        let bytesPerContact = (first.end - first.start) / 8
        guard bytesPerContact == 6 else { throw DescriptorError.missingFingerFields }
        guard let scan = scanTimeBit else { throw DescriptorError.missingField("Scan Time") }
        guard let count = contactCountBit else { throw DescriptorError.missingField("Contact Count") }
        guard let button = buttonBits[rid] else { throw DescriptorError.missingField("Button 1") }
        guard let lx = logicalXMax, let ly = logicalYMax,
              let px = physicalXMaxMM, let py = physicalYMaxMM else {
            throw DescriptorError.badPhysicalUnit
        }
        let total = bitCursor[rid, default: 8]
        return PTPLayout(reportID: rid, contactSlots: fingerBlocks.count,
                         bytesPerContact: bytesPerContact, fingersOffset: first.start / 8,
                         scanTimeOffset: scan / 8, contactCountOffset: count / 8,
                         buttonOffset: button / 8, buttonBit: button % 8,
                         logicalXMax: lx, logicalYMax: ly,
                         physicalXMaxMM: px, physicalYMaxMM: py,
                         totalPayloadBytes: (total + 7) / 8)
    }

    private func readUInt(_ bytes: [UInt8]) -> UInt32 {
        var v: UInt32 = 0
        for (i, b) in bytes.enumerated() { v |= UInt32(b) << (8 * i) }
        return v
    }

    private func readSInt(_ bytes: [UInt8]) -> Int32 {
        let v = readUInt(bytes)
        switch bytes.count {
        case 1: return Int32(Int8(bitPattern: UInt8(v & 0xFF)))
        case 2: return Int32(Int16(bitPattern: UInt16(v & 0xFFFF)))
        default: return Int32(bitPattern: v)
        }
    }

    private func sign4(_ v: UInt32) -> Int32 {
        let n = Int32(v & 0x0F)
        return n & 0x08 != 0 ? n - 16 : n
    }

    /// HID Unit: nibble 0 = system (1 SI Linear → cm, 3 English → in),
    /// nibble 1 = length exponent (must be 1 → pure length).
    private func physicalToMM(_ physical: Int32, _ unit: UInt32, _ exp: Int32) -> Double? {
        if physical == 0, unit == 0 { return nil }
        let system = unit & 0x0F
        let nib = Int32((unit >> 4) & 0x0F)
        let lengthExp = nib & 0x08 != 0 ? nib - 16 : nib
        guard lengthExp == 1 else { return nil }
        let scale: Double
        switch system {
        case 1: scale = 10.0
        case 3: scale = 25.4
        default: return nil
        }
        return Double(physical) * pow(10, Double(exp)) * scale
    }
}
