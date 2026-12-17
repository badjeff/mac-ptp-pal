// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation
import PTPCore

/// Discovers a generic PTP digitizer, opens it, performs the feature
/// handshake in PTPDevice, and forwards decoded frames to the pipeline.
final class DeviceCoordinator: ObservableObject {
    static let shared = DeviceCoordinator()

    @Published private(set) var attachedName = "No PTP touchpad detected"
    @Published private(set) var lastMessage = "Starting…"

    private var device: PTPDevice?

    private init() {}

    func start() {
        HIDDeviceManager.shared.onDeviceAdded = { [weak self] descriptor in
            Task { @MainActor in self?.attach(descriptor) }
        }
        HIDDeviceManager.shared.onDeviceRemoved = { [weak self] descriptor in
            Task { @MainActor in
                guard self?.device?.descriptor.id == descriptor.id else { return }
                self?.device?.close()
                self?.device = nil
                self?.attachedName = "No PTP touchpad detected"
            }
        }
        HIDDeviceManager.shared.start()
    }

    func stop() {
        device?.close()
        device = nil
    }

    private func attach(_ descriptor: PTPDeviceDescriptor) {
        guard device == nil else { return }
        let ptp = PTPDevice(descriptor)
        ptp.onFrame = { frame, hostNow in EventPipeline.shared.receive(frame, hostNow: hostNow) }
        ptp.onStatus = { [weak self] message in
            Task { @MainActor in
                self?.lastMessage = message
                TouchPreviewState.shared.setStatus(message)
            }
        }
        guard ptp.open() else {
            lastMessage = "Failed to open \(descriptor.name)"
            return
        }
        device = ptp
        attachedName = descriptor.name
        if let layout = ptp.layout {
            TouchPreviewState.shared.setGeometry(width: layout.physicalXMaxMM,
                                                height: layout.physicalYMaxMM)
            EventPipeline.shared.setPadGeometry(width: layout.physicalXMaxMM,
                                                height: layout.physicalYMaxMM)
        }
        lastMessage = "Ready: \(descriptor.name)"
    }
}
