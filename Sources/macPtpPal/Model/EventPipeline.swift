// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import CoreFoundation
import Foundation
import PTPCore

/// Hot path. Frames arrive on the main run loop directly from the HID
/// callback and are handed to the gesture engine with no queue hops,
/// coalescing or throttling — the same model as the reference app.
/// Scroll momentum and cursor coast are paced by 60 Hz CFRunLoopTimers.
final class EventPipeline: ObservableObject, @unchecked Sendable {
    static let shared = EventPipeline()

    private let scanClock = ScanClock()
    private lazy var engine = GestureEngine(out: InputInjector.shared)
    private var activity: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?
    private var glideTimer: CFRunLoopTimer?
    @Published private(set) var isEnabled = true

    private init() {}

    @MainActor
    func start() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .macPtpPalConfigChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyConfig() }
        }
        applyConfig()

        let timer = CFRunLoopTimerCreateWithHandler(
            nil, CFAbsoluteTimeGetCurrent() + 1.0 / 60.0, 1.0 / 60.0, 0, 0
        ) { [weak self] _ in
            guard let self else { return }
            let now = Timestamp.now()
            self.engine.tick(now: now)
            guard let step = self.engine.glideStep(now: now) else { return }
            InputInjector.shared.setEventTime(now)
            InputInjector.shared.moveCursorBy(
                dx: Int32(clamping: Int(step.dxPixels)),
                dy: Int32(clamping: Int(step.dyPixels))
            )
        }
        if let timer {
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
            glideTimer = timer
        }

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
            reason: "mac-ptp-pal cursor tracking"
        )
    }

    @MainActor
    private func applyConfig() {
        let config = ConfigStore.shared.config
        engine.tapDragEnabled = config.tapDragEnabled
        engine.oneFingerTap = TapAction(rawValue: config.tap1Action) ?? .none
        engine.twoFingerTap = TapAction(rawValue: config.tap2Action) ?? .none
        engine.smartZoomEnabled = config.smartZoomEnabled
        engine.threeFingerTap = TapAction(rawValue: config.tap3Action) ?? .none
        engine.fourFingerTap = TapAction(rawValue: config.tap4Action) ?? .none
        engine.swipeUp3Action = SystemGesture(rawValue: config.swipeUp3Action) ?? .none
        engine.swipeDown3Action = SystemGesture(rawValue: config.swipeDown3Action) ?? .none
        engine.notificationCenterEnabled = config.notificationCenterEnabled
        engine.pinch4Action = SystemGesture(rawValue: config.pinch4Action) ?? .none
        engine.spread4Action = SystemGesture(rawValue: config.spread4Action) ?? .none
        engine.twoFingerScrollEnabled = config.twoFingerScrollEnabled
        engine.glide.settings.enabled = config.glideEnabled
        engine.glide.settings.decay = config.glideDecay
        engine.glide.settings.minLaunchMMPerSec = config.glideStartVelocity
        engine.glide.settings.maxDuration = config.glideMaxDuration
    }

    @MainActor
    func stop() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        self.configObserver = nil
        if let timer = glideTimer {
            CFRunLoopRemoveTimer(CFRunLoopGetMain(), timer, .commonModes)
            CFRunLoopTimerInvalidate(timer)
            glideTimer = nil
        }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        self.activity = nil
    }

    func setEnabled(_ value: Bool) {
        isEnabled = value
        engine.reset()
        if !value {
            _ = InputInjector.shared.cancelInertia()
            InputInjector.shared.setLeftButtonHeld(nil)
        }
    }

    func setPadGeometry(width: Double, height: Double) {
        engine.padWidthMM = max(width, 1)
    }

    func receive(_ frame: PTPFrame, hostNow: Timestamp) {
        guard isEnabled else { return }
        let aligned = scanClock.observe(raw: frame.scanTime100us, hostNow: hostNow)
        engine.onFrame(frame, at: aligned)
        TouchPreviewState.shared.publish(frame, mode: engine.modeLabel)
    }
}
