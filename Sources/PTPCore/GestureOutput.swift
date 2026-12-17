// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

public enum Phase: Sendable, Equatable {
    case began, changed, ended, cancelled
}

public enum SwipeAxis: Sendable, Equatable {
    case horizontal, vertical
}

public enum MouseButton: Sendable, Equatable {
    case left, right, middle
}

public enum SystemGesture: Int, Sendable, Equatable {
    case none = 0
    case missionControl = 1
    case appExpose = 2
    case notificationCenter = 3
    case launchpad = 4
    case showDesktop = 5
}

public enum TapAction: Int, Sendable, Equatable {
    case none = 0
    case left = 1
    case right = 2
    case middle = 3
}

/// The gesture core emits pixel deltas and physical-mm gesture values.
/// All event construction, timestamps and phase encoding live in the
/// platform output implementation.
public protocol GestureOutput: AnyObject {
    func setEventTime(_ timestamp: Timestamp)
    /// `nil` releases the integrated button; `true` holds it.
    func setLeftButtonHeld(_ held: Bool?)
    func moveCursorBy(dx: Int32, dy: Int32)
    func click(_ button: MouseButton)
    func smartZoom()
    /// `dx`/`dy` are millimetres of centroid travel this frame.
    func scroll(dx: Double, dy: Double, phase: Phase)
    func scrollInertia(vx: Double, vy: Double)
    /// Scale-change ratio (dimensionless) and degrees respectively.
    func pinch(_ delta: Double, phase: Phase)
    func rotate(_ degrees: Double, phase: Phase)
    /// Signed progress in ±1 units, velocity in mm/s.
    func swipe(_ axis: SwipeAxis, progress: Double, velocity: Double, phase: Phase)
    func systemGesture(_ gesture: SystemGesture)
    /// Returns true if a live coast was stopped.
    func cancelInertia() -> Bool
    func pinchAdmissibleNow() -> Bool
    func rotateAdmissibleNow() -> Bool
    func swipeAdmissibleNow(_ axis: SwipeAxis) -> Bool
}
