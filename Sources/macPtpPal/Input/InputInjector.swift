// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import AppKit
import ApplicationServices
import CoreFoundation
import CoreGraphics
import Foundation
import PTPCore

@_silgen_name("CoreDockSendNotification")
private func coreDockSendNotification(_ name: CFString, _ unused: UnsafeMutableRawPointer?) -> Void

/// All calls happen on the main run loop (the HID callback thread), the
/// same threading model the reference uses.
final class InputInjector: GestureOutput {
    static let shared = InputInjector()

    private let source: CGEventSource? = CGEventSource(stateID: .combinedSessionState)
    private var eventTime = Timestamp.now()
    private var leftButtonHeld: Bool?
    private var leftButtonCount: Int64 = 1

    private var clickCount: Int64 = 0
    private var lastClickButton: MouseButton?
    private var lastClickAt = Timestamp(nanoseconds: 0)
    private var lastClickPoint = CGPoint.zero

    private var scrollCarryX = 0.0
    private var scrollCarryY = 0.0
    private var scrollLastTime: Timestamp?

    private var momentumVX = 0.0
    private var momentumVY = 0.0
    private var momentumCarryX = 0.0
    private var momentumCarryY = 0.0
    private var momentumLastTick: Timestamp?
    private var momentumBegan = false
    private var momentumTimer: CFRunLoopTimer?

    private init() {}

    var isTrusted: Bool { AXIsProcessTrusted() }

    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true]
            as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - GestureOutput

    func setEventTime(_ timestamp: Timestamp) { eventTime = timestamp }

    func setLeftButtonHeld(_ held: Bool?) {
        let shouldHold = held == true
        guard shouldHold != (leftButtonHeld == true) else { return }
        let count: Int64
        if shouldHold {
            count = recordClick(.left)
            leftButtonCount = count
            leftButtonHeld = true
        } else {
            count = leftButtonHeld == true ? leftButtonCount : 1
            leftButtonHeld = nil
        }
        postButton(.left, down: shouldHold, count: count)
    }

    func moveCursorBy(dx: Int32, dy: Int32) {
        guard dx != 0 || dy != 0 else { return }
        guard let base = CGEvent(source: nil)?.location else { return }
        var point = CGPoint(x: base.x + Double(dx), y: base.y + Double(dy))
        if let desktop = Self.desktopRect() {
            point.x = min(max(point.x, desktop.minX), desktop.maxX - 1)
            point.y = min(max(point.y, desktop.minY), desktop.maxY - 1)
        }
        let type: CGEventType = leftButtonHeld == true ? .leftMouseDragged : .mouseMoved
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: .left) else { return }
        event.setIntegerValueField(CGEventField(rawValue: 35)!, value: Int64(dx)) // deltaX
        event.setIntegerValueField(CGEventField(rawValue: 36)!, value: Int64(dy)) // deltaY
        event.timestamp = eventTime.nanoseconds
        event.post(tap: .cghidEventTap)
    }

    func click(_ button: MouseButton) {
        let count = recordClick(button)
        postButton(button, down: true, count: count)
        postButton(button, down: false, count: count)
    }

    func scroll(dx: Double, dy: Double, phase: Phase) {
        let sign = 1.0 // natural scroll
        if phase == .began {
            scrollCarryX = 0
            scrollCarryY = 0
            scrollLastTime = nil
        }
        let now = eventTime
        let dt: Double
        if let previous = scrollLastTime {
            dt = min(max(now.durationSince(previous), 0.001), 0.100)
        } else {
            dt = 1.0 / 60.0
        }
        scrollLastTime = now
        let pixelsX = sign * accelerateScroll(dx / dt) * dt
        let pixelsY = sign * accelerateScroll(dy / dt) * dt

        let totalX = scrollCarryX + pixelsX
        let totalY = scrollCarryY + pixelsY
        let intX = Int32(clamping: Int(totalX.rounded(.towardZero)))
        let intY = Int32(clamping: Int(totalY.rounded(.towardZero)))
        scrollCarryX = totalX - Double(intX)
        scrollCarryY = totalY - Double(intY)
        if phase == .changed && intX == 0 && intY == 0 { return }
        postScroll(x: intX, y: intY, scrollPhase: phase, momentumPhase: .cancelled, at: now)
    }

    func scrollInertia(vx: Double, vy: Double) {
        let speed = hypot(vx, vy)
        guard speed >= 25.0 else { return }
        _ = cancelInertia()
        momentumVX = vx
        momentumVY = vy
        momentumCarryX = 0
        momentumCarryY = 0
        momentumLastTick = nil
        momentumBegan = false
        let timer = CFRunLoopTimerCreateWithHandler(
            nil, CFAbsoluteTimeGetCurrent() + 1.0 / 60.0, 1.0 / 60.0, 0, 0
        ) { [weak self] _ in self?.momentumTick() }
        guard let timer else { return }
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
        momentumTimer = timer
    }

    func cancelInertia() -> Bool {
        guard momentumTimer != nil else { return false }
        if let timer = momentumTimer {
            CFRunLoopRemoveTimer(CFRunLoopGetMain(), timer, .commonModes)
            CFRunLoopTimerInvalidate(timer)
        }
        momentumTimer = nil
        momentumVX = 0
        momentumVY = 0
        momentumCarryX = 0
        momentumCarryY = 0
        momentumLastTick = nil
        let wasBegan = momentumBegan
        momentumBegan = false
        if wasBegan {
            postScroll(x: 0, y: 0, scrollPhase: .cancelled, momentumPhase: .ended,
                       at: Timestamp.now())
        }
        return true
    }

    func pinch(_ delta: Double, phase: Phase) {
        synthesizeGesture(subtype: 0x08, phase: phase, field: 0x71, value: Float(delta))
    }

    func rotate(_ degrees: Double, phase: Phase) {
        synthesizeGesture(subtype: 0x05, phase: phase, field: 0x72, value: Float(degrees))
    }

    func smartZoom() {
        guard let event = CGEvent(source: source) else { return }
        event.setIntegerValueField(CGEventField(rawValue: 55)!, value: 29)
        event.setIntegerValueField(CGEventField(rawValue: 110)!, value: 22)
        event.timestamp = eventTime.nanoseconds
        event.post(tap: .cghidEventTap)
    }

    func swipe(_ axis: SwipeAxis, progress: Double, velocity: Double, phase: Phase) {
        let originOffset = -progress
        let motion: Int64 = axis == .horizontal ? 1 : 2
        let dockPhase: Int64
        switch phase {
        case .began: dockPhase = 1
        case .changed: dockPhase = 2
        case .ended: dockPhase = 4
        case .cancelled: dockPhase = 8
        }
        guard let event = CGEvent(source: source) else { return }
        event.setIntegerValueField(CGEventField(rawValue: 55)!, value: 30)
        event.setIntegerValueField(CGEventField(rawValue: 110)!, value: 23)
        event.setIntegerValueField(CGEventField(rawValue: 132)!, value: dockPhase)
        event.setIntegerValueField(CGEventField(rawValue: 123)!, value: motion)
        event.setDoubleValueField(CGEventField(rawValue: 124)!, value: originOffset)
        let bits = Int64(Int32(bitPattern: Float(originOffset).bitPattern))
        event.setIntegerValueField(CGEventField(rawValue: 135)!, value: bits)
        if phase == .ended || phase == .cancelled {
            let clamped = min(max(velocity, -8.0), 8.0)
            event.setDoubleValueField(CGEventField(rawValue: 129)!, value: clamped)
            event.setDoubleValueField(CGEventField(rawValue: 130)!, value: clamped)
        }
        event.timestamp = eventTime.nanoseconds
        event.post(tap: CGEventTapLocation.cgSessionEventTap)
    }

    func systemGesture(_ gesture: SystemGesture) {
        switch gesture {
        case .none: return
        case .missionControl:
            coreDockSendNotification("com.apple.expose.awake" as CFString, nil)
        case .appExpose:
            coreDockSendNotification("com.apple.expose.front.awake" as CFString, nil)
        case .showDesktop:
            coreDockSendNotification("com.apple.showdesktop.awake" as CFString, nil)
        case .launchpad:
            coreDockSendNotification("com.apple.launchpad.toggle" as CFString, nil)
        case .notificationCenter:
            NSWorkspace.shared.open(
                URL(fileURLWithPath: "/System/Library/CoreServices/NotificationCenter.app"))
        }
    }

    func pinchAdmissibleNow() -> Bool { true }
    func rotateAdmissibleNow() -> Bool { true }
    func swipeAdmissibleNow(_ axis: SwipeAxis) -> Bool { true }

    private static func desktopRect() -> CGRect? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        guard count > 0 else { return nil }
        var result = CGDisplayBounds(ids[0])
        for i in 1 ..< Int(count) { result = result.union(CGDisplayBounds(ids[i])) }
        return result
    }

    // MARK: - Posting

    private func recordClick(_ button: MouseButton) -> Int64 {
        let location = CGEvent(source: nil)?.location ?? .zero
        let near = lastClickButton == button
            && eventTime.durationSince(lastClickAt) < 0.500
            && hypot(location.x - lastClickPoint.x, location.y - lastClickPoint.y) < 5.0
        clickCount = near ? clickCount + 1 : 1
        lastClickButton = button
        lastClickAt = eventTime
        lastClickPoint = location
        return clickCount
    }

    private func postButton(_ button: MouseButton, down: Bool, count: Int64) {
        let type: CGEventType
        switch (button, down) {
        case (.left, true): type = .leftMouseDown
        case (.left, false): type = .leftMouseUp
        case (.right, true): type = .rightMouseDown
        case (.right, false): type = .rightMouseUp
        case (.middle, true): type = .otherMouseDown
        case (.middle, false): type = .otherMouseUp
        }
        let location = CGEvent(source: nil)?.location ?? .zero
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: location,
                                  mouseButton: button == .left ? .left
                                      : (button == .right ? .right : .center)) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: count)
        event.timestamp = eventTime.nanoseconds
        event.post(tap: .cghidEventTap)
    }

    private func accelerateScroll(_ v: Double) -> Double {
        let mag = abs(v)
        if mag == 0 { return 0 }
        let exponent = 1.3
        let reference = 60.0
        let linear = 20.0 * pow(reference, 1.0 - exponent)
        return (v < 0 ? -1.0 : 1.0) * linear * pow(mag, exponent)
    }

    private func postScroll(x: Int32, y: Int32, scrollPhase: Phase,
                            momentumPhase: Phase, at timestamp: Timestamp) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                                  wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else { return }
        event.setIntegerValueField(CGEventField(rawValue: 88)!, value: 1) // continuous
        event.setIntegerValueField(CGEventField(rawValue: 93)!,
                                   value: Int64(clamping: Int(Double(y) * 65536.0)))
        event.setIntegerValueField(CGEventField(rawValue: 94)!,
                                   value: Int64(clamping: Int(Double(x) * 65536.0)))
        event.setIntegerValueField(CGEventField(rawValue: 96)!, value: Int64(y))
        event.setIntegerValueField(CGEventField(rawValue: 97)!, value: Int64(x))
        event.setIntegerValueField(CGEventField(rawValue: 99)!, value: cgScrollPhase(scrollPhase))
        event.setIntegerValueField(CGEventField(rawValue: 123)!, value: cgMomentumPhase(momentumPhase))
        event.timestamp = timestamp.nanoseconds
        event.post(tap: CGEventTapLocation.cgSessionEventTap)
    }

    private func cgScrollPhase(_ phase: Phase) -> Int64 {
        switch phase {
        case .began: return 1
        case .changed: return 2
        case .ended: return 4
        case .cancelled: return 0
        }
    }

    private func cgMomentumPhase(_ phase: Phase) -> Int64 {
        switch phase {
        case .began: return 1
        case .changed: return 2
        case .ended: return 3
        case .cancelled: return 0
        }
    }

    private func iohidPhase(_ phase: Phase) -> UInt32 {
        switch phase {
        case .began: return 1
        case .changed: return 2
        case .ended: return 4
        case .cancelled: return 8
        }
    }

    private func momentumTick() {
        guard momentumTimer != nil else { return }
        let now = Timestamp.now()
        let dt: Double
        if let previous = momentumLastTick {
            dt = min(max(now.durationSince(previous), 0.001), 0.100)
        } else {
            dt = 1.0 / 60.0
        }
        momentumLastTick = now
        let factor = pow(0.05, dt)
        momentumVX *= factor
        momentumVY *= factor
        if hypot(momentumVX, momentumVY) < 5.0 {
            _ = cancelInertia()
            return
        }
        let pxX = accelerateScroll(momentumVX) * dt
        let pxY = accelerateScroll(momentumVY) * dt
        let totalX = momentumCarryX + pxX
        let totalY = momentumCarryY + pxY
        let intX = Int32(clamping: Int(totalX.rounded(.towardZero)))
        let intY = Int32(clamping: Int(totalY.rounded(.towardZero)))
        momentumCarryX = totalX - Double(intX)
        momentumCarryY = totalY - Double(intY)
        let phase: Phase = momentumBegan ? .changed : .began
        momentumBegan = true
        postScroll(x: intX, y: intY, scrollPhase: .cancelled, momentumPhase: phase, at: now)
    }

    private struct SystemQueueElement {
        var timestamp: UInt64
        var deviceID: UInt64 = 0
        var options: UInt32 = 0x02
        var eventCount: UInt32 = 2
    }

    private struct DigitizerEventData {
        var size: UInt32 = UInt32(MemoryLayout<DigitizerEventData>.size)
        var type: UInt32 = 11
        var timestamp: UInt64
        var options: UInt32 = 0x02
        var positionX: Int32 = 0
        var positionY: Int32 = 0
        var positionZ: Int32 = 0
        var transducerIndex: UInt32 = 0
        var transducerType: UInt32 = 0x23
        var identity: UInt32 = 0
        var eventMask: UInt32 = 0
        var childEventMask: UInt32 = 0
        var buttonMask: UInt32 = 0
        var tipPressure: Int32 = 0
        var barrelPressure: Int32 = 0
        var twist: Int32 = 0
        var orientationType: UInt32 = 2
        var orientationQuality: Int32 = 0
        var orientationDensity: Int32 = 0
        var orientationIrregularity: Int32 = 0
        var orientationMajorRadius: Int32 = 0
        var orientationMinorRadius: Int32 = 0
    }

    private struct VendorDefinedEventData {
        var size: UInt32
        var type: UInt32 = 1
        var timestamp: UInt64
        var options: UInt32 = 0
        var usagePage: UInt16 = 0xFF00
        var usage: UInt16 = 0x1777
        var version: UInt32 = 1
        var length: UInt32 = 40
    }

    private func synthesizeGesture(subtype: UInt32, phase: Phase, field: UInt8, value: Float) {
        let timestamp = eventTime.nanoseconds
        guard let proto = CGEvent(source: nil) else { return }
        proto.type = CGEventType(rawValue: 29)!
        proto.flags = CGEventFlags(rawValue: 0x100)
        proto.timestamp = timestamp
        guard var data = proto.data as Data? else { return }
        let mutable = NSMutableData(data: data)
        if mutable.length >= 24 {
            mutable.replaceBytes(in: NSRange(location: mutable.length - 24, length: 24),
                                 withBytes: nil, length: 0)
        }

        let queueSize = UInt32(MemoryLayout<SystemQueueElement>.size)
        let parentSize = UInt32(MemoryLayout<DigitizerEventData>.size)
        let vendorStructSize = UInt32(MemoryLayout<VendorDefinedEventData>.size)
        let vendorTotal = vendorStructSize + 40
        let total = UInt16(truncatingIfNeeded: queueSize + vendorTotal + parentSize).bigEndian
        withUnsafeBytes(of: total) { mutable.appendBytes($0.baseAddress!, length: 2) }
        let marker: [UInt8] = [0x10, 0x6D]
        mutable.append(marker, length: 2)

        let queue = SystemQueueElement(timestamp: timestamp)
        withUnsafeBytes(of: queue) { mutable.appendBytes($0.baseAddress!, length: Int(queueSize)) }

        let parent = DigitizerEventData(timestamp: timestamp)
        withUnsafeBytes(of: parent) { mutable.appendBytes($0.baseAddress!, length: Int(parentSize)) }

        let vendor = VendorDefinedEventData(size: vendorTotal, timestamp: timestamp)
        withUnsafeBytes(of: vendor) {
            mutable.appendBytes($0.baseAddress!, length: Int(vendorStructSize))
        }
        let zeros = [UInt8](repeating: 0, count: 40)
        mutable.append(zeros, length: 40)

        appendFieldU32(mutable, field: 0x6E, value: subtype)
        appendFieldU32(mutable, field: 0x6F, value: 0)
        appendFieldU32(mutable, field: 0x70, value: 0)
        appendFieldU32(mutable, field: 0x84, value: iohidPhase(phase))
        appendFieldU32(mutable, field: 0x85, value: 0)
        appendFieldF32(mutable, field: field, value: value)
        appendFieldF32(mutable, field: 0x8B, value: 0)
        appendFieldF32(mutable, field: 0x8C, value: 0)

        data = mutable as Data
        guard let event = CGEvent(withDataAllocator: nil, data: data as CFData) else { return }
        event.post(tap: CGEventTapLocation.cgSessionEventTap)
    }

    private func appendFieldU32(_ data: NSMutableData, field: UInt8, value: UInt32) {
        let count = UInt16(1).bigEndian
        withUnsafeBytes(of: count) { data.appendBytes($0.baseAddress!, length: 2) }
        let type: UInt8 = 0x40
        withUnsafeBytes(of: type) { data.appendBytes($0.baseAddress!, length: 1) }
        withUnsafeBytes(of: field) { data.appendBytes($0.baseAddress!, length: 1) }
        let payload = value.bigEndian
        withUnsafeBytes(of: payload) { data.appendBytes($0.baseAddress!, length: 4) }
    }

    private func appendFieldF32(_ data: NSMutableData, field: UInt8, value: Float) {
        let count = UInt16(1).bigEndian
        withUnsafeBytes(of: count) { data.appendBytes($0.baseAddress!, length: 2) }
        let type: UInt8 = 0xC0
        withUnsafeBytes(of: type) { data.appendBytes($0.baseAddress!, length: 1) }
        withUnsafeBytes(of: field) { data.appendBytes($0.baseAddress!, length: 1) }
        let payload = value.bitPattern.bigEndian
        withUnsafeBytes(of: payload) { data.appendBytes($0.baseAddress!, length: 4) }
    }
}

private extension NSMutableData {
    func appendBytes(_ pointer: UnsafeRawPointer, length: Int) {
        append(pointer, length: length)
    }
}
