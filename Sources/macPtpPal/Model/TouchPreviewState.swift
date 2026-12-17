// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation
import PTPCore

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
}

final class TouchPreviewState: ObservableObject {
    static let shared = TouchPreviewState()

    @Published private(set) var contacts: [PTPContact] = []
    @Published private(set) var padWidthMM: Double = 100
    @Published private(set) var padHeightMM: Double = 60
    @Published private(set) var statusLine = "Waiting for a PTP touchpad…"
    @Published private(set) var modeLabel = "idle"

    private let activeFlag = Flag()

    private init() {}

    func setActive(_ value: Bool) { activeFlag.set(value) }

    func setGeometry(width: Double, height: Double) {
        padWidthMM = max(width, 1)
        padHeightMM = max(height, 1)
    }

    func setStatus(_ text: String) { statusLine = text }

    /// Called on the pipeline queue; hop to main only while the preview is
    /// visible so the hot path never touches SwiftUI.
    nonisolated func publish(_ frame: PTPFrame, mode: String) {
        let contacts = frame.contacts.filter { $0.confidence }
        let count = frame.contacts.filter { $0.tip && $0.confidence }.count
        let scan = frame.scanTime100us
        guard activeFlag.get() else { return }
        Task { @MainActor [weak self] in
            guard let self, self.activeFlag.get() else { return }
            self.contacts = contacts
            self.modeLabel = mode
            self.statusLine = String(format: "contacts: %d   scan: %u   mode: %@",
                                     count, scan, mode)
        }
    }
}
