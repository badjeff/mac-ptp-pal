// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation
import IOKit
import IOKit.hid
import PTPCore

/// One opened PTP HID device: parses its descriptor, performs the Windows-style
/// feature handshake, and streams decoded touch frames.
final class PTPDevice {
    private let device: IOHIDDevice
    private var reportBuffer: [UInt8] = []
    private var opened = false

    let descriptor: PTPDeviceDescriptor
    private(set) var layout: PTPLayout?
    private(set) var handshakeLog: [String] = []

    var onFrame: ((PTPFrame, Timestamp) -> Void)?
    var onStatus: ((String) -> Void)?

    init(_ descriptor: PTPDeviceDescriptor) {
        self.descriptor = descriptor
        self.device = descriptor.device
    }

    deinit { close() }

    func open() -> Bool {
        guard !opened else { return true }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            log("IOHIDDeviceOpen failed: \(result)")
            return false
        }
        opened = true

        guard let descData = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString)
                as? Data else {
            log("No report descriptor property")
            close()
            return false
        }
        do {
            layout = try HIDDescriptorParser([UInt8](descData)).parse()
        } catch {
            log("Descriptor parse failed: \(error)")
            close()
            return false
        }
        guard let layout else { close(); return false }
        log("layout: id=\(layout.reportID) slots=\(layout.contactSlots) " +
            "\(layout.physicalXMaxMM)x\(layout.physicalYMaxMM)mm bytes=\(layout.totalPayloadBytes)")

        handshake()

        reportBuffer = [UInt8](repeating: 0, count: max(layout.totalPayloadBytes, 64))
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(),
                                       CFRunLoopMode.commonModes.rawValue as CFString)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device,
            &reportBuffer,
            CFIndex(reportBuffer.count),
            { context, result, _, _, _, report, length in
                guard let context, result == kIOReturnSuccess else { return }
                let owner = Unmanaged<PTPDevice>.fromOpaque(context).takeUnretainedValue()
                let bytes = Array(UnsafeBufferPointer(start: report, count: Int(length)))
                owner.deliver(bytes)
            },
            context
        )
        return true
    }

    func close() {
        guard opened else { return }
        IOHIDDeviceRegisterInputReportCallback(device, &reportBuffer, 0, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(),
                                         CFRunLoopMode.commonModes.rawValue as CFString)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        opened = false
    }

    private func deliver(_ bytes: [UInt8]) {
        guard let layout, let frame = PTPReportDecoder.decode(bytes, layout: layout) else { return }
        onFrame?(frame, Timestamp.now())
    }

    // MARK: - Feature handshake (Windows PTP emulation)

    private func handshake() {
        // Device Capabilities (0x02) and HQA (0x03) are read-only; logging
        // them makes descriptor/handshake mismatches visible.
        _ = getFeature(0x02, length: 2)
        _ = getFeature(0x03, length: 257) // report ID + 256-byte HQA blob: full Windows-style GET

        let modeReport: UInt8 = 0x08
        let switchReport: UInt8 = 0x05
        let before = getFeature(modeReport, length: 2)
        log("GET_FEATURE id=8 InputMode => \(hex(before))")

        let setMode = setFeature(modeReport, bytes: [modeReport, 0x03])
        log("SET_FEATURE id=8 InputMode=3 => \(setMode)")
        let after = getFeature(modeReport, length: 2)
        log("GET_FEATURE id=8 InputMode => \(hex(after))")

        let setSwitch = setFeature(switchReport, bytes: [switchReport, 0x03])
        log("SET_FEATURE id=5 FunctionSwitch=3 => \(setSwitch)")
        let switches = getFeature(switchReport, length: 2)
        log("GET_FEATURE id=5 FunctionSwitch => \(hex(switches))")
    }

    private func getFeature(_ id: UInt8, length: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: length)
        var len = CFIndex(length)
        let status = buf.withUnsafeMutableBufferPointer { p -> IOReturn in
            IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature,
                                 CFIndex(id), p.baseAddress!, &len)
        }
        guard status == kIOReturnSuccess else { return [] }
        return Array(buf.prefix(max(0, Int(len))))
    }

    @discardableResult
    private func setFeature(_ id: UInt8, bytes: [UInt8]) -> IOReturn {
        bytes.withUnsafeBufferPointer { p in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature,
                                 CFIndex(id), p.baseAddress!, CFIndex(bytes.count))
        }
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func log(_ message: String) {
        handshakeLog.append(message)
        NSLog("mac-ptp-pal: %@", message)
        onStatus?(message)
    }
}
