// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

public struct GlideSettings: Sendable {
    public var enabled = true
    public var decay: Double = 0.93
    public var minLaunchMMPerSec: Double = 60
    public var maxMMPerSec: Double = 500
    public var maxDuration: TimeInterval = 2.95
    public var pixelsPerMM: Double = 25
    public var tickMin: TimeInterval = 0.004
    public var tickMax: TimeInterval = 0.040
    public init() {}
}

public struct GlideStep: Sendable {
    public let dxPixels: Double
    public let dyPixels: Double
}

public final class Glide {
    private struct Sample {
        let x: Double
        let y: Double
        let t: Timestamp
    }

    public var settings: GlideSettings
    private var history: [Sample] = []
    private let capacity = 6

    private var vx = 0.0
    private var vy = 0.0
    private var carryX = 0.0
    private var carryY = 0.0
    private var tick: TimeInterval = 0.008
    private var nextStepAt = Timestamp.now()
    private var startedAt = Timestamp.now()
    private var active = false

    public init(settings: GlideSettings = GlideSettings()) { self.settings = settings }

    public var isActive: Bool { active }

    public func cancel() { reset() }

    public func reset() {
        history.removeAll(keepingCapacity: true)
        active = false
        vx = 0
        vy = 0
        carryX = 0
        carryY = 0
    }

    public func sample(_ x: Double, _ y: Double, at t: Timestamp) {
        history.append(Sample(x: x, y: y, t: t))
        if history.count > capacity { history.removeFirst(history.count - capacity) }
    }

    public func launch(at now: Timestamp) -> Bool {
        guard settings.enabled, history.count >= 2 else { return false }
        let newest = history[history.count - 1]
        let previous = history[history.count - 2]
        let dt = newest.t.durationSince(previous.t)
        guard dt >= 0.001 else { return false }
        let span = newest.t.durationSince(history[0].t)
        guard span > 0 else { return false }

        tick = min(max(span / Double(history.count - 1), settings.tickMin), settings.tickMax)
        var newVX = (newest.x - previous.x) / dt * settings.pixelsPerMM
        var newVY = (newest.y - previous.y) / dt * settings.pixelsPerMM
        let speedMM = hypot(newVX, newVY) / settings.pixelsPerMM
        guard speedMM >= settings.minLaunchMMPerSec else { return false }

        let cap = settings.maxMMPerSec * settings.pixelsPerMM
        let speed = hypot(newVX, newVY)
        if speed > cap {
            let scale = cap / speed
            newVX *= scale
            newVY *= scale
        }

        vx = newVX
        vy = newVY
        carryX = 0
        carryY = 0
        startedAt = now
        nextStepAt = now.adding(tick)
        active = true
        return true
    }

    public func step(now: Timestamp) -> GlideStep? {
        guard active, now >= nextStepAt else { return nil }
        var totalX = 0.0
        var totalY = 0.0
        var steps = 0

        while now >= nextStepAt, steps < 16 {
            let fx = carryX + vx * tick
            let fy = carryY + vy * tick
            let wholeX = fx.rounded(.towardZero)
            let wholeY = fy.rounded(.towardZero)
            carryX = fx - wholeX
            carryY = fy - wholeY
            totalX += wholeX
            totalY += wholeY

            vx *= settings.decay
            vy *= settings.decay
            nextStepAt = nextStepAt.adding(tick)
            steps += 1

            if now.durationSince(startedAt) > settings.maxDuration {
                active = false
                break
            }
        }

        if !active || (totalX == 0 && totalY == 0 && hypot(vx, vy) < 2.0) {
            active = false
            return nil
        }
        return GlideStep(dxPixels: totalX, dyPixels: totalY)
    }
}
