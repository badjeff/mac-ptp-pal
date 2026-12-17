// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

// All distances are millimetres, all velocities mm/s, all times monotonic.

private let tapMaxMoveMM = 1.0
private let tapMaxDuration = 0.150
private let motionDeadZoneMM = 0.04
private let panLockMM = 0.4
private let panAlignmentCosMin = 0.97
private let pinchLockRatio = 0.04
private let rotateLockRad = 4.0 * Double.pi / 180.0
private let anchoredFingerFloorMM = 0.3
private let swipeAxisLockMM = 3.0
private let swipeProgressRefMM = 50.0
private let partialLiftRejoinWindow = 0.080
private let partialLiftRejoinDriftMM = 10.0
private let scrollVelocityAlpha = 0.4
private let defaultFrameDT = 0.008
private let pinchRotateHysteresis = 1.5
private let twoFingerContactWindow = 0.007
private let smartZoomDoubleTapWindow = 0.50
private let smartZoomDoubleTapDriftMM = 8.0

private struct CursorAccel {
    let pxPerMMAtRef = 25.0
    let exponent = 1.0
    let refMMPerSec = 80.0

    func pixelsPerSecond(_ v: Double) -> Double {
        let mag = abs(v)
        if mag == 0 { return 0 }
        let linear = pxPerMMAtRef * pow(refMMPerSec, 1.0 - exponent)
        return (v < 0 ? -1.0 : 1.0) * linear * pow(mag, exponent)
    }
}

private struct Tracked {
    var x: Double
    var y: Double
    var prevX: Double
    var prevY: Double
    var downX: Double
    var downY: Double
    var downAt: Timestamp
    var maxMoveSq: Double
}

private enum GestureKind: Equatable {
    case idle
    case oneFinger
    case twoUnclassified
    case twoPan
    case twoPinchRotate
    case threeFinger
    case fourFinger
    case swipeLatched
}

private enum PinchRotateDominant: Equatable {
    case pinch
    case rotate
}

private struct TwoFingerBaseline {
    var initialDistance: Double
    var initialAngle: Double
    var initialA: (id: UInt8, x: Double, y: Double)
    var initialB: (id: UInt8, x: Double, y: Double)
    var lastCentroid: (x: Double, y: Double)
    var prevScale = 1.0
    var prevAngle: Double
    var dominant: PinchRotateDominant = .pinch
    var scrollVelocity: (x: Double, y: Double) = (0, 0)
    var lastScrollTime: Timestamp?
    var pinchRotLockPending = false
    var pinchAdmitted: Bool
    var rotateAdmitted: Bool
    var startX = 0.0
    var leftTravel = 0.0
    var startedNearRightEdge = false
}

private struct MultiBaseline {
    var initialCentroid: (x: Double, y: Double)
    var axis: SwipeAxis?
    var beganPosted = false
    var horizontalAdmitted: Bool
    var verticalAdmitted: Bool
    var lastCentroid: (x: Double, y: Double)
    var lastCentroidTime: Timestamp?
    var velocity: (x: Double, y: Double) = (0, 0)
    var initialSpread: Double?
    var prevSpread: Double?
    var spreadAction: SystemGesture?
}

private struct TwoFingerRecent {
    var baseline: TwoFingerBaseline
    var kind: GestureKind
    var startedAt: Timestamp
    var maxMoveSq: Double
    var survivingID: UInt8
    var survivingPos: (x: Double, y: Double)
    var liftTime: Timestamp
}

private struct PendingTwoFingerTap {
    var startedAt: Timestamp
    var maxMoveSq: Double
}

private struct DeferredTwoFingerTap {
    var at: Timestamp
    var point: (x: Double, y: Double)
    var action: TapAction
}

private func angleDelta(_ a: Double, _ b: Double) -> Double {
    var d = a - b
    while d > Double.pi { d -= 2 * Double.pi }
    while d <= -Double.pi { d += 2 * Double.pi }
    return d
}

public final class GestureEngine {
    public let glide = Glide()

    public var tapDragEnabled = true
    public var oneFingerTap: TapAction = .left
    public var twoFingerTap: TapAction = .right
    public var smartZoomEnabled = true
    public var threeFingerTap: TapAction = .none
    public var fourFingerTap: TapAction = .none
    public var twoFingerScrollEnabled = true
    public var padWidthMM = 100.0
    public var swipeUp3Action: SystemGesture = .missionControl
    public var swipeDown3Action: SystemGesture = .appExpose
    public var notificationCenterEnabled = true
    public var pinch4Action: SystemGesture = .launchpad
    public var spread4Action: SystemGesture = .showDesktop
    private let tapDragWindow = 0.200
    private let tapDragHoldStart = 0.200
    private let tapDragDriftMM = 2.0

    private let out: GestureOutput
    private let cursorAccel = CursorAccel()

    private var contacts: [UInt8: Tracked] = [:]
    private var kind: GestureKind = .idle
    private var startedAt = Timestamp.now()
    private var maxMoveSq = 0.0
    private var twoBaseline: TwoFingerBaseline?
    private var multiBaseline: MultiBaseline?
    private var pendingMotion: (dx: Double, dy: Double, dt: TimeInterval)?
    private var cursorCarryX = 0.0
    private var cursorCarryY = 0.0
    private var previousFrameAt: Timestamp?
    private var pendingTwoFingerTap: PendingTwoFingerTap?
    private var deferredTwoFingerTap: DeferredTwoFingerTap?
    private var twoFingerRecent: TwoFingerRecent?
    private var bornDuringCoast = false
    private var coastInterrupted = false
    private var multiFingerCount = 0
    private var suppressOneFingerClick = false
    private var previousButton = false
    private var sessionDown: (x: Double, y: Double)?
    private var tapArmedAt: Timestamp?
    private var tapAnchor: (x: Double, y: Double)?
    private var dragPending = false
    private var dragPendingAt = Timestamp.now()
    private var dragLatched = false

    public init(out: GestureOutput) { self.out = out }

    public func reset() {
        contacts.removeAll()
        kind = .idle
        startedAt = Timestamp.now()
        maxMoveSq = 0.0
        twoBaseline = nil
        multiBaseline = nil
        pendingMotion = nil
        cursorCarryX = 0
        cursorCarryY = 0
        previousFrameAt = nil
        pendingTwoFingerTap = nil
        deferredTwoFingerTap = nil
        twoFingerRecent = nil
        bornDuringCoast = false
        coastInterrupted = false
        multiFingerCount = 0
        suppressOneFingerClick = false
        previousButton = false
        sessionDown = nil
        tapArmedAt = nil
        tapAnchor = nil
        dragPending = false
        dragLatched = false
        glide.reset()
    }

    public func glideStep(now: Timestamp) -> GlideStep? {
        glide.step(now: now)
    }

    public func tick(now: Timestamp) {
        guard let pending = deferredTwoFingerTap,
              now.durationSince(pending.at) >= smartZoomDoubleTapWindow else { return }
        deferredTwoFingerTap = nil
        out.setEventTime(now)
        emitTap(pending.action)
    }

    private func handleTwoFingerTap(at now: Timestamp, point: (x: Double, y: Double)) {
        if let pending = deferredTwoFingerTap {
            let withinWindow = now.durationSince(pending.at) <= smartZoomDoubleTapWindow
            let drift = hypot(point.x - pending.point.x, point.y - pending.point.y)
            if withinWindow && drift <= smartZoomDoubleTapDriftMM {
                deferredTwoFingerTap = nil
                out.setEventTime(now)
                out.smartZoom()
                return
            }
            out.setEventTime(now)
            emitTap(pending.action)
        }
        deferredTwoFingerTap = DeferredTwoFingerTap(
            at: now, point: point, action: twoFingerTap)
    }

    private func emitTwoFingerTap(at now: Timestamp, point: (x: Double, y: Double)) {
        if smartZoomEnabled {
            handleTwoFingerTap(at: now, point: point)
        } else {
            emitTap(count: 2)
        }
    }

    private func emitTap(count: Int) {
        let action: TapAction
        switch count {
        case 1: action = oneFingerTap
        case 2: action = twoFingerTap
        case 3: action = threeFingerTap
        default: action = fourFingerTap
        }
        emitTap(action)
    }

    private func emitTap(_ action: TapAction) {
        guard action != .none else { return }
        let button: MouseButton
        switch action {
        case .left: button = .left
        case .right: button = .right
        case .middle: button = .middle
        case .none: return
        }
        out.click(button)
    }

    private func emitSystemGesture(_ action: SystemGesture) {
        guard action != .none else { return }
        out.systemGesture(action)
    }

    private func spreadOf(_ active: [PTPContact]) -> Double {
        guard active.count >= 2 else { return 0 }
        var sum = 0.0
        var count = 0
        for i in 0 ..< active.count {
            for j in (i + 1) ..< active.count {
                sum += hypot(active[i].xMM - active[j].xMM, active[i].yMM - active[j].yMM)
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    public var modeLabel: String {
        switch kind {
        case .idle: return "idle"
        case .oneFinger: return "oneFinger"
        case .twoUnclassified: return "twoUnclassified"
        case .twoPan: return "twoPan"
        case .twoPinchRotate: return "twoPinchRotate"
        case .threeFinger: return "threeFinger"
        case .fourFinger: return "fourFinger"
        case .swipeLatched: return "swipeLatched"
        }
    }

    // MARK: - Frame entry

    public func onFrame(_ frame: PTPFrame, at now: Timestamp) {
        let frameDT: TimeInterval
        if let previous = previousFrameAt {
            frameDT = min(max(now.durationSince(previous), 0.001), 0.100)
        } else {
            frameDT = defaultFrameDT
        }
        previousFrameAt = now

        out.setEventTime(now)

        if frame.button != previousButton {
            if frame.button && glide.isActive { glide.cancel() }
            out.setLeftButtonHeld(frame.button ? true : nil)
            previousButton = frame.button
        }

        let active = frame.contacts.filter { $0.tip }
        var next: [UInt8: Tracked] = [:]
        next.reserveCapacity(active.count)
        for c in active {
            let previous = contacts[c.id]
            let px = previous?.x ?? c.xMM
            let py = previous?.y ?? c.yMM
            let dx = c.xMM - (previous?.downX ?? c.xMM)
            let dy = c.yMM - (previous?.downY ?? c.yMM)
            let moved = max(dx * dx + dy * dy, previous?.maxMoveSq ?? 0)
            next[c.id] = Tracked(
                x: c.xMM, y: c.yMM,
                prevX: px, prevY: py,
                downX: previous?.downX ?? c.xMM,
                downY: previous?.downY ?? c.yMM,
                downAt: previous?.downAt ?? now,
                maxMoveSq: moved
            )
            if moved > maxMoveSq { maxMoveSq = moved }
        }
        contacts = next

        let newKind = classify(active.count)
        if newKind != kind { transition(newKind, active: active, now: now) }
        if !active.isEmpty { dispatch(active, now: now, frameDT: frameDT) }
    }

    private func classify(_ n: Int) -> GestureKind {
        if kind == .swipeLatched && n > 0 { return .swipeLatched }
        switch n {
        case 0:
            return .idle
        case 1:
            return .oneFinger
        case 2:
            switch kind {
            case .twoPan, .twoPinchRotate, .twoUnclassified: return kind
            default: return .twoUnclassified
            }
        case 3:
            switch kind {
            case .threeFinger, .fourFinger: return kind
            default: return .threeFinger
            }
        default:
            switch kind {
            case .threeFinger, .fourFinger: return kind
            default: return .fourFinger
            }
        }
    }

    // MARK: - Transitions

    private func transition(_ newKind: GestureKind, active: [PTPContact], now: Timestamp) {
        if kind == .idle, newKind != .idle {
            if glide.isActive { coastInterrupted = true }
            if out.cancelInertia() { bornDuringCoast = true }
            glide.cancel()
        }
        let bc = bornDuringCoast
        let priorRecent = twoFingerRecent
        twoFingerRecent = nil

        switch kind {
        case .oneFinger:
            pendingMotion = nil
            cursorCarryX = 0
            cursorCarryY = 0
            let pendingTap = pendingTwoFingerTap
            pendingTwoFingerTap = nil
            let suppressResidual = suppressOneFingerClick
            suppressOneFingerClick = false
            let canGlide = !bc && !suppressResidual && pendingTap == nil && !dragLatched
            if newKind == .idle {
                if dragLatched {
                    out.setLeftButtonHeld(nil)
                    dragLatched = false
                    dragPending = false
                    tapArmedAt = nil
                    tapAnchor = nil
                } else if bc {
                    // No click for a touch born while stopping a fling.
                } else if let p = pendingTap {
                    let totalDuration = now.durationSince(p.startedAt)
                    let combinedMove = sqrt(max(p.maxMoveSq, maxMoveSq))
                    if !coastInterrupted,
                       totalDuration < tapMaxDuration, combinedMove < tapMaxMoveMM {
                        emitTwoFingerTap(
                            at: now,
                            point: priorRecent?.baseline.lastCentroid
                                ?? sessionDown ?? (x: 0, y: 0))
                    }
                } else if suppressResidual {
                    // Tail of a non-tap 2F gesture.
                } else {
                    let duration = now.durationSince(startedAt)
                    if !coastInterrupted,
                       duration < tapMaxDuration, sqrt(maxMoveSq) < tapMaxMoveMM {
                        emitTap(count: 1)
                        if tapDragEnabled, let down = sessionDown {
                            tapArmedAt = now
                            tapAnchor = down
                        }
                    }
                }
                if canGlide { _ = glide.launch(at: now) }
            } else if dragLatched {
                out.setLeftButtonHeld(nil)
                dragLatched = false
                dragPending = false
                tapArmedAt = nil
                tapAnchor = nil
            } else {
                dragPending = false
            }

        case .twoPan:
            let v = twoBaseline?.scrollVelocity ?? (x: 0.0, y: 0.0)
            if newKind == .idle, let b = twoBaseline,
               b.startedNearRightEdge, b.leftTravel > 10 {
                if notificationCenterEnabled { emitSystemGesture(.notificationCenter) }
            }
            out.scroll(dx: 0, dy: 0, phase: .ended)
            out.scrollInertia(vx: v.x, vy: v.y)
            if newKind == .oneFinger {
                suppressOneFingerClick = true
                capturePartialLift(active: active, now: now)
            }

        case .twoPinchRotate:
            out.pinch(0, phase: .ended)
            out.rotate(0, phase: .ended)
            if newKind == .oneFinger {
                suppressOneFingerClick = true
                capturePartialLift(active: active, now: now)
            }

        case .twoUnclassified:
            let duration = now.durationSince(startedAt)
            let tapEligible = duration < tapMaxDuration && sqrt(maxMoveSq) < tapMaxMoveMM
            if newKind == .idle {
                if !bc && !coastInterrupted && tapEligible {
                    emitTwoFingerTap(at: now,
                                     point: twoBaseline?.lastCentroid ?? (x: 0, y: 0))
                }
            } else if newKind == .oneFinger {
                if bc || !tapEligible {
                    suppressOneFingerClick = true
                    if !bc { capturePartialLift(active: active, now: now) }
                } else {
                    pendingTwoFingerTap = PendingTwoFingerTap(
                        startedAt: startedAt, maxMoveSq: maxMoveSq)
                }
            }

        case .threeFinger, .fourFinger:
            if let b = multiBaseline, b.beganPosted, let axis = b.axis {
                let cumulative: Double
                switch axis {
                case .horizontal: cumulative = b.lastCentroid.x - b.initialCentroid.x
                case .vertical: cumulative = b.lastCentroid.y - b.initialCentroid.y
                }
                let progress = cumulative / swipeProgressRefMM
                let velocity = axis == .horizontal ? b.velocity.x : b.velocity.y
                out.swipe(axis, progress: progress, velocity: velocity, phase: .ended)
                if multiFingerCount == 3, axis == .vertical {
                    emitSystemGesture(progress < 0 ? swipeUp3Action : swipeDown3Action)
                } else if let action = b.spreadAction {
                    emitSystemGesture(action)
                }
                kind = .swipeLatched
                startedAt = now
                maxMoveSq = 0
                twoBaseline = nil
                multiBaseline = nil
                return
            }
            if !bc && !coastInterrupted {
                let duration = now.durationSince(startedAt)
                if duration < tapMaxDuration, sqrt(maxMoveSq) < tapMaxMoveMM {
                    emitTap(count: multiFingerCount)
                }
            }

        case .idle, .swipeLatched:
            break
        }

        kind = newKind
        startedAt = now
        maxMoveSq = 0
        twoBaseline = nil
        multiBaseline = nil
        if newKind == .idle {
            bornDuringCoast = false
            coastInterrupted = false
            multiFingerCount = 0
        }

        switch newKind {
        case .oneFinger:
            if let first = active.first {
                sessionDown = (x: first.xMM, y: first.yMM)
            }

        case .twoUnclassified where active.count == 2:
            if let recent = priorRecent, tryRestorePartialLift(recent, active: active, now: now) {
                return
            }
            let a = active[0]
            let b = active[1]
            if let ta = contacts[a.id]?.downAt, let tb = contacts[b.id]?.downAt {
                let gap = ta > tb ? ta.durationSince(tb) : tb.durationSince(ta)
                if gap <= twoFingerContactWindow {
                    for c in active {
                        guard var tracked = contacts[c.id] else { continue }
                        tracked.downX = c.xMM
                        tracked.downY = c.yMM
                        tracked.downAt = now
                        tracked.maxMoveSq = 0
                        contacts[c.id] = tracked
                    }
                }
            }
            let centroid = (x: (a.xMM + b.xMM) / 2, y: (a.yMM + b.yMM) / 2)
            let dx = b.xMM - a.xMM
            let dy = b.yMM - a.yMM
            let distance = max(sqrt(dx * dx + dy * dy), 1e-9)
            let angle = atan2(dy, dx)
            twoBaseline = TwoFingerBaseline(
                initialDistance: distance,
                initialAngle: angle,
                initialA: (a.id, a.xMM, a.yMM),
                initialB: (b.id, b.xMM, b.yMM),
                lastCentroid: centroid,
                prevAngle: angle,
                pinchAdmitted: out.pinchAdmissibleNow(),
                rotateAdmitted: out.rotateAdmissibleNow(),
                startX: centroid.x,
                startedNearRightEdge: centroid.x > padWidthMM - 10
            )

        case .threeFinger, .fourFinger:
            multiFingerCount = max(multiFingerCount, active.count)
            let cx = active.reduce(0) { $0 + $1.xMM } / Double(active.count)
            let cy = active.reduce(0) { $0 + $1.yMM } / Double(active.count)
            multiBaseline = MultiBaseline(
                initialCentroid: (x: cx, y: cy),
                horizontalAdmitted: out.swipeAdmissibleNow(.horizontal),
                verticalAdmitted: out.swipeAdmissibleNow(.vertical),
                lastCentroid: (x: cx, y: cy)
            )

        default:
            break
        }
    }

    private func capturePartialLift(active: [PTPContact], now: Timestamp) {
        guard active.count == 1, let baseline = twoBaseline else { return }
        let surviving = active[0]
        twoFingerRecent = TwoFingerRecent(
            baseline: baseline,
            kind: kind,
            startedAt: startedAt,
            maxMoveSq: maxMoveSq,
            survivingID: surviving.id,
            survivingPos: (surviving.xMM, surviving.yMM),
            liftTime: now
        )
    }

    private func tryRestorePartialLift(_ recent: TwoFingerRecent, active: [PTPContact],
                                       now: Timestamp) -> Bool {
        guard active.count == 2 else { return false }
        let age = now.durationSince(recent.liftTime)
        guard age <= partialLiftRejoinWindow else { return false }
        let a = active[0]
        let b = active[1]
        let surviving: PTPContact
        if a.id == recent.survivingID { surviving = a }
        else if b.id == recent.survivingID { surviving = b }
        else { return false }
        let dx = surviving.xMM - recent.survivingPos.x
        let dy = surviving.yMM - recent.survivingPos.y
        guard sqrt(dx * dx + dy * dy) <= partialLiftRejoinDriftMM else { return false }

        var baseline = recent.baseline
        let centroid = (x: (a.xMM + b.xMM) / 2, y: (a.yMM + b.yMM) / 2)
        let ddx = b.xMM - a.xMM
        let ddy = b.yMM - a.yMM
        baseline.initialDistance = max(sqrt(ddx * ddx + ddy * ddy), 1e-9)
        baseline.initialAngle = atan2(ddy, ddx)
        baseline.initialA = (a.id, a.xMM, a.yMM)
        baseline.initialB = (b.id, b.xMM, b.yMM)
        baseline.lastCentroid = centroid
        baseline.prevScale = 1.0
        baseline.prevAngle = baseline.initialAngle
        baseline.pinchRotLockPending = false

        kind = recent.kind
        startedAt = recent.startedAt
        maxMoveSq = max(maxMoveSq, recent.maxMoveSq)
        twoBaseline = baseline

        switch recent.kind {
        case .twoPan:
            _ = out.cancelInertia()
            out.scroll(dx: 0, dy: 0, phase: .began)
        case .twoPinchRotate:
            out.pinch(0, phase: .began)
            out.rotate(0, phase: .began)
        default:
            break
        }
        return true
    }

    // MARK: - Dispatch

    private func dispatch(_ active: [PTPContact], now: Timestamp, frameDT: TimeInterval) {
        switch kind {
        case .idle, .swipeLatched:
            break
        case .oneFinger:
            dispatchOne(active, now: now, frameDT: frameDT)
        case .twoUnclassified, .twoPan, .twoPinchRotate:
            dispatchTwo(active, now: now)
        case .threeFinger, .fourFinger:
            dispatchSwipe(active, now: now)
        }
    }

    private func dispatchOne(_ active: [PTPContact], now: Timestamp, frameDT: TimeInterval) {
        let c = active[0]
        guard let tr = contacts[c.id] else { return }

        if let recent = twoFingerRecent {
            if now.durationSince(recent.liftTime) <= partialLiftRejoinWindow {
                pendingMotion = nil
                return
            }
            twoFingerRecent = nil
        }

        if tapDragEnabled, let armed = tapArmedAt, let anchor = tapAnchor {
            if !dragLatched {
                let drift = hypot(tr.x - anchor.x, tr.y - anchor.y)
                if (!dragPending && now.durationSince(armed) > tapDragWindow)
                    || drift > tapDragDriftMM {
                    tapArmedAt = nil
                    tapAnchor = nil
                    dragPending = false
                } else if !dragPending {
                    dragPending = true
                    dragPendingAt = now
                } else if now.durationSince(dragPendingAt) >= tapDragHoldStart {
                    out.setLeftButtonHeld(true)
                    dragLatched = true
                }
            }
        }

        let maxMove = sqrt(tr.maxMoveSq)
        let duration = now.durationSince(startedAt)
        if maxMove < tapMaxMoveMM && duration < tapMaxDuration {
            pendingMotion = nil
            return
        }

        let dx = tr.x - tr.prevX
        let dy = tr.y - tr.prevY
        if let buffered = pendingMotion {
            if abs(buffered.dx) > motionDeadZoneMM || abs(buffered.dy) > motionDeadZoneMM {
                let pixels = cursorPixels(buffered.dx, buffered.dy, dt: buffered.dt)
                if pixels.x != 0 || pixels.y != 0 {
                    out.moveCursorBy(dx: pixels.x, dy: pixels.y)
                }
            }
        }
        pendingMotion = (dx, dy, frameDT)
        glide.sample(tr.x, tr.y, at: now)
    }

    private func cursorPixels(_ dxMM: Double, _ dyMM: Double, dt: TimeInterval) -> (x: Int32, y: Int32) {
        guard dt > 0 else { return (0, 0) }
        let vx = dxMM / dt
        let vy = dyMM / dt
        let pxX = cursorAccel.pixelsPerSecond(vx) * dt
        let pxY = cursorAccel.pixelsPerSecond(vy) * dt
        let totalX = cursorCarryX + pxX
        let totalY = cursorCarryY + pxY
        let intX = Int32(clamping: Int(totalX.rounded(.towardZero)))
        let intY = Int32(clamping: Int(totalY.rounded(.towardZero)))
        cursorCarryX = totalX - Double(intX)
        cursorCarryY = totalY - Double(intY)
        return (intX, intY)
    }

    private func dispatchTwo(_ active: [PTPContact], now: Timestamp) {
        guard active.count == 2, var base = twoBaseline else { return }
        let a = active[0]
        let b = active[1]
        let centroid = (x: (a.xMM + b.xMM) / 2, y: (a.yMM + b.yMM) / 2)
        let dx = b.xMM - a.xMM
        let dy = b.yMM - a.yMM
        let distance = max(sqrt(dx * dx + dy * dy), 1e-9)
        let angle = atan2(dy, dx)

        if kind == .twoUnclassified {
            let maxMove = sqrt(maxMoveSq)
            let duration = now.durationSince(startedAt)
            if maxMove < tapMaxMoveMM && duration < tapMaxDuration {
                base.lastCentroid = centroid
                base.prevScale = distance / base.initialDistance
                base.prevAngle = angle
                twoBaseline = base
                return
            }

            let initialA: (x: Double, y: Double)
            let initialB: (x: Double, y: Double)
            if a.id == base.initialA.id {
                initialA = (base.initialA.x, base.initialA.y)
                initialB = (base.initialB.x, base.initialB.y)
            } else {
                initialA = (base.initialB.x, base.initialB.y)
                initialB = (base.initialA.x, base.initialA.y)
            }
            let dax = a.xMM - initialA.x
            let day = a.yMM - initialA.y
            let dbx = b.xMM - initialB.x
            let dby = b.yMM - initialB.y
            let commonX = (dax + dbx) * 0.5
            let commonY = (day + dby) * 0.5
            let differentialX = (dax - dbx) * 0.5
            let differentialY = (day - dby) * 0.5
            let commonMag = sqrt(commonX * commonX + commonY * commonY)
            let differentialMag = sqrt(differentialX * differentialX + differentialY * differentialY)
            let daMag = sqrt(dax * dax + day * day)
            let dbMag = sqrt(dbx * dbx + dby * dby)
            let minPerFinger = min(daMag, dbMag)
            let maxPerFinger = max(daMag, dbMag)
            let alignment = daMag > 0 && dbMag > 0
                ? (dax * dbx + day * dby) / (daMag * dbMag) : -1.0
            let marginOK = commonMag > differentialMag * 1.2
            let balance = maxPerFinger > 0 ? minPerFinger / maxPerFinger : 0
            let balanceOK = balance >= 0.3
            let aligned = alignment > panAlignmentCosMin
            let panQualified = marginOK && (balanceOK || aligned)

            let panRaw = commonMag / panLockMM
            let pinchRaw = abs(distance / base.initialDistance - 1.0) / pinchLockRatio
            let rotRaw = abs(angleDelta(angle, base.initialAngle)) / rotateLockRad
            let pan = panQualified && twoFingerScrollEnabled ? panRaw : 0
            let pinchRotAdmissible = minPerFinger >= tapMaxMoveMM || minPerFinger < anchoredFingerFloorMM
            let alignPenalty = min(max(1.0 - alignment, 0.0), 1.0)
            let pinch = pinchRotAdmissible && base.pinchAdmitted ? pinchRaw * alignPenalty : 0
            let rot = pinchRotAdmissible && base.rotateAdmitted ? rotRaw * alignPenalty : 0

            if pan >= 1 || pinch >= 1 || rot >= 1 {
                var newKind: GestureKind
                if pan >= 1 && pan >= pinch && pan >= rot {
                    newKind = .twoPan
                } else {
                    let pinchOrRot = max(pinch, rot)
                    let panLenient = twoFingerScrollEnabled && commonMag > differentialMag * 1.2
                        ? commonMag / panLockMM : 0
                    if (panLenient > pinchOrRot || aligned) && !base.pinchRotLockPending {
                        base.pinchRotLockPending = true
                        twoBaseline = base
                        return
                    }
                    newKind = .twoPinchRotate
                }
                kind = newKind
                switch newKind {
                case .twoPan:
                    out.scroll(dx: 0, dy: 0, phase: .began)
                case .twoPinchRotate:
                    out.pinch(0, phase: .began)
                    out.rotate(0, phase: .began)
                    base.dominant = rot > pinch ? .rotate : .pinch
                default:
                    break
                }
            }
        }

        switch kind {
        case .twoPan:
            let ddx = centroid.x - base.lastCentroid.x
            let ddy = centroid.y - base.lastCentroid.y
            if abs(ddx) > motionDeadZoneMM || abs(ddy) > motionDeadZoneMM {
                if let previousTime = base.lastScrollTime {
                    let dt = max(now.durationSince(previousTime), 1e-3)
                    base.scrollVelocity.x = scrollVelocityAlpha * (ddx / dt)
                        + (1 - scrollVelocityAlpha) * base.scrollVelocity.x
                    base.scrollVelocity.y = scrollVelocityAlpha * (ddy / dt)
                        + (1 - scrollVelocityAlpha) * base.scrollVelocity.y
                }
                base.lastScrollTime = now
                base.leftTravel = max(base.leftTravel, base.startX - centroid.x)
                out.scroll(dx: ddx, dy: ddy, phase: .changed)
                base.lastCentroid = centroid
            }

        case .twoPinchRotate:
            let scale = distance / base.initialDistance
            let scaleDelta = scale - base.prevScale
            let angleD = angleDelta(angle, base.prevAngle)
            let pinchStrength = abs(scaleDelta) / pinchLockRatio
            let rotStrength = abs(angleD) / rotateLockRad
            switch base.dominant {
            case .pinch where rotStrength > pinchStrength * pinchRotateHysteresis:
                base.dominant = .rotate
            case .rotate where pinchStrength > rotStrength * pinchRotateHysteresis:
                base.dominant = .pinch
            default:
                break
            }
            switch base.dominant {
            case .pinch where abs(scaleDelta) > 1e-4:
                out.pinch(scaleDelta, phase: .changed)
            case .rotate where abs(angleD) > 1e-4:
                out.rotate(angleD * 180 / Double.pi, phase: .changed)
            default:
                break
            }
            base.prevScale = scale
            base.prevAngle = angle

        default:
            break
        }

        if kind != .twoPan { base.lastCentroid = centroid }
        twoBaseline = base
    }

    private func dispatchSwipe(_ active: [PTPContact], now: Timestamp) {
        guard var base = multiBaseline else { return }
        let cx = active.reduce(0) { $0 + $1.xMM } / Double(active.count)
        let cy = active.reduce(0) { $0 + $1.yMM } / Double(active.count)
        let dx = cx - base.initialCentroid.x
        let dy = cy - base.initialCentroid.y

        if base.axis == nil {
            if abs(dx) < swipeAxisLockMM && abs(dy) < swipeAxisLockMM {
                base.lastCentroid = (cx, cy)
                multiBaseline = base
                return
            }
            let candidate: SwipeAxis = abs(dx) >= abs(dy) ? .horizontal : .vertical
            let admitted = candidate == .horizontal ? base.horizontalAdmitted : base.verticalAdmitted
            if !admitted {
                base.lastCentroid = (cx, cy)
                multiBaseline = base
                return
            }
            base.axis = candidate
        }
        guard let axis = base.axis else { return }

        if let previousTime = base.lastCentroidTime {
            let dt = max(now.durationSince(previousTime), 1e-3)
            let instantX = (cx - base.lastCentroid.x) / dt
            let instantY = (cy - base.lastCentroid.y) / dt
            base.velocity.x = scrollVelocityAlpha * instantX + (1 - scrollVelocityAlpha) * base.velocity.x
            base.velocity.y = scrollVelocityAlpha * instantY + (1 - scrollVelocityAlpha) * base.velocity.y
        }
        base.lastCentroid = (cx, cy)
        base.lastCentroidTime = now

        if active.count >= 4 {
            let spread = spreadOf(active)
            if base.initialSpread == nil {
                base.initialSpread = spread
                base.prevSpread = spread
            } else if let initial = base.initialSpread, initial > 0,
                      base.prevSpread != nil {
                let ratio = spread / initial
                if base.spreadAction == nil, abs(ratio - 1) > 0.04,
                   hypot(dx, dy) < 0.4 {
                    base.spreadAction = ratio < 1 ? pinch4Action : spread4Action
                }
                base.prevSpread = spread
            }
        }

        let signedProgress = axis == .horizontal
            ? dx / swipeProgressRefMM : dy / swipeProgressRefMM
        let phase: Phase
        if base.beganPosted {
            phase = .changed
        } else {
            base.beganPosted = true
            phase = .began
        }
        out.swipe(axis, progress: signedProgress, velocity: 0, phase: phase)
        multiBaseline = base
    }
}
