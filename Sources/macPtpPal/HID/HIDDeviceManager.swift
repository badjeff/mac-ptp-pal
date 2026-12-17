// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import IOKit
import IOKit.hid

enum PTPAccessStatus: String {
    case unknown, granted, denied
    var label: String {
        switch self {
        case .unknown: return "Not requested"
        case .granted: return "Granted"
        case .denied: return "Denied"
        }
    }
}

struct PTPDeviceDescriptor: Identifiable, Hashable {
    let id: Int
    let device: IOHIDDevice
    let name: String
    let vendorID: Int
    let productID: Int

    init(_ device: IOHIDDevice) {
        self.device = device
        id = ObjectIdentifier(device).hashValue
        func integer(_ key: String) -> Int {
            (IOHIDDeviceGetProperty(device, key as CFString) as? Int) ?? 0
        }
        name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)
            ?? "Unknown touchpad"
        vendorID = integer(kIOHIDVendorIDKey)
        productID = integer(kIOHIDProductIDKey)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: PTPDeviceDescriptor, rhs: PTPDeviceDescriptor) -> Bool {
        lhs.id == rhs.id
    }
}

/// Generic PTP device discovery. Matches the standard Digitizer / Touch Pad
/// usage pair (0x0D / 0x05), so any conforming Precision Touchpad works.
final class HIDDeviceManager: ObservableObject {
    static let shared = HIDDeviceManager()

    @Published private(set) var devices: [PTPDeviceDescriptor] = []
    @Published private(set) var isRunning = false
    @Published private(set) var accessStatus: PTPAccessStatus = .unknown

    var onDeviceAdded: ((PTPDeviceDescriptor) -> Void)?
    var onDeviceRemoved: ((PTPDeviceDescriptor) -> Void)?

    private var manager: IOHIDManager?
    private var matchingRegistered = false
    private var removalRegistered = false
    private var accessTimer: DispatchSourceTimer?

    private init() {}

    func start() {
        guard manager == nil else { return }
        refreshAccessStatus()
        guard accessStatus == .granted else {
            requestInputMonitoringAccess()
            return
        }
        openManager()
    }

    func requestInputMonitoringAccess() {
        DispatchQueue.main.async {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            self.refreshAccessStatus()
            if self.accessStatus == .granted { self.openManager() }
            else { self.scheduleAccessRetry() }
        }
    }

    func openInputMonitoringSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")
        else { return }
        NSWorkspace.shared.open(url)
    }

    func stop() {
        accessTimer?.cancel()
        accessTimer = nil
        guard let manager else { return }
        if matchingRegistered {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            matchingRegistered = false
        }
        if removalRegistered {
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            removalRegistered = false
        }
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(),
                                          CFRunLoopMode.commonModes.rawValue as CFString)
        self.manager = nil
        DispatchQueue.main.async { self.isRunning = false }
    }

    func refresh() {
        guard let manager else { start(); return }
        if let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            for d in set { handleAdded(d) }
        }
    }

    private func openManager() {
        guard manager == nil, accessStatus == .granted else { return }
        let hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: 0x0D,
            kIOHIDDeviceUsageKey as String: 0x05,
        ]
        IOHIDManagerSetDeviceMatching(hidManager, matching as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(hidManager, CFRunLoopGetMain(),
                                        CFRunLoopMode.commonModes.rawValue as CFString)
        let status = IOHIDManagerOpen(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else {
            NSLog("mac-ptp-pal: IOHIDManagerOpen failed: \(status)")
            if status == kIOReturnNotPermitted {
                setAccessStatus(.denied)
                scheduleAccessRetry()
            }
            return
        }
        manager = hidManager
        accessTimer?.cancel()
        accessTimer = nil

        let context = Unmanaged.passUnretained(self).toOpaque()
        let added: IOHIDDeviceCallback = { ctx, result, _, device in
            guard let ctx, result == kIOReturnSuccess else { return }
            let owner = Unmanaged<HIDDeviceManager>.fromOpaque(ctx).takeUnretainedValue()
            owner.handleAdded(device)
        }
        let removed: IOHIDDeviceCallback = { ctx, _, _, device in
            guard let ctx else { return }
            let owner = Unmanaged<HIDDeviceManager>.fromOpaque(ctx).takeUnretainedValue()
            owner.handleRemoved(device)
        }
        IOHIDManagerRegisterDeviceMatchingCallback(hidManager, added, context)
        matchingRegistered = true
        IOHIDManagerRegisterDeviceRemovalCallback(hidManager, removed, context)
        removalRegistered = true

        DispatchQueue.main.async {
            self.isRunning = true
            if let set = IOHIDManagerCopyDevices(hidManager) as? Set<IOHIDDevice> {
                for d in set { self.handleAdded(d) }
            }
        }
    }

    private func refreshAccessStatus() {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: setAccessStatus(.granted)
        case kIOHIDAccessTypeDenied: setAccessStatus(.denied)
        default: setAccessStatus(.unknown)
        }
    }

    private func setAccessStatus(_ status: PTPAccessStatus) {
        if Thread.isMainThread { accessStatus = status }
        else { DispatchQueue.main.async { self.accessStatus = status } }
    }

    private func scheduleAccessRetry() {
        guard accessTimer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + 1.5, repeating: 1.5, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.refreshAccessStatus()
            guard self.accessStatus == .granted else { return }
            self.accessTimer?.cancel()
            self.accessTimer = nil
            self.openManager()
        }
        source.resume()
        accessTimer = source
    }

    private func handleAdded(_ device: IOHIDDevice) {
        let d = PTPDeviceDescriptor(device)
        DispatchQueue.main.async {
            if !self.devices.contains(d) { self.devices.append(d) }
            self.onDeviceAdded?(d)
        }
    }

    private func handleRemoved(_ device: IOHIDDevice) {
        let d = PTPDeviceDescriptor(device)
        DispatchQueue.main.async {
            self.devices.removeAll { $0.id == d.id }
            self.onDeviceRemoved?(d)
        }
    }
}
