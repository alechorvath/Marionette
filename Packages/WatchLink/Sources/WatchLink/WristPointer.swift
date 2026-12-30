// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One reading of the Watch's motion sensors, in Core Motion's axes: x to the right of the display,
/// y to its top, z out of it.
public struct WristSample: Sendable, Hashable {
    /// Radians per second.
    public var rotationRate: SIMD3<Double>
    /// The direction of gravity, of length 1.
    public var gravity: SIMD3<Double>
    /// Seconds, on the clock of ``WristPointer/pause(until:)``.
    public var time: Double

    public init(rotationRate: SIMD3<Double>, gravity: SIMD3<Double>, time: Double) {
        self.rotationRate = rotationRate
        self.gravity = gravity
        self.time = time
    }
}

/// Moves the pointer by the wrist: ``WatchSettings/WristControl/airMouse`` and
/// ``WatchSettings/WristControl/tilt``.
///
/// The touchscreen comes first: ``pause(until:)`` keeps the wrist from moving the pointer while a
/// finger does, or shakes the Watch as it lands and lifts.
public struct WristPointer: Sendable, Hashable {
    /// Turning, in radians per second, that is a hand's tremor and moves nothing.
    static let restingRate = 0.04
    /// Points per radian of slow turning. Turning the forearm by 30° crosses some 300 points.
    static let pointsPerRadian = 600.0
    /// Rates, in radians per second, between which the pointer speeds up to ``maximumGain``.
    static let rates = 0.5...3.0
    static let maximumGain = 2.5
    /// Tilt, in radians, that a resting wrist strays by (6°), and that gives the full speed (30°).
    static let tilts = 0.105...0.524
    /// Points per second at full tilt.
    static let fullTiltSpeed = 900.0
    /// Longest time one sample moves the pointer for, so that a gap does not fling it.
    static let maximumStep = 0.05

    public var settings: WatchSettings
    /// The hand is to the right of the display, as with a Watch on the left wrist.
    public var handIsToTheRight: Bool
    /// The tilt that keeps the pointer still.
    private var neutral: SIMD2<Double>?
    private var filter = JitterFilter()
    private var lastTime: Double?
    private var pausedUntil = -Double.infinity

    public init(settings: WatchSettings, handIsToTheRight: Bool) {
        self.settings = settings
        self.handIsToTheRight = handIsToTheRight
    }

    public mutating func pause(until time: Double) {
        pausedUntil = max(pausedUntil, time)
    }

    /// Takes how the wrist is held at the next sample as its resting position.
    public mutating func recalibrate() {
        neutral = nil
        filter = JitterFilter()
        lastTime = nil
    }

    /// How far the pointer goes for a sample, in points, x to the right and y down; `nil` when it
    /// stays.
    public mutating func movement(for sample: WristSample) -> SIMD2<Double>? {
        defer { lastTime = sample.time }
        guard let lastTime, sample.time > lastTime else {
            if neutral == nil { neutral = Self.tilt(sample.gravity) }
            return nil
        }
        let elapsed = min(sample.time - lastTime, Self.maximumStep)
        let speed = switch settings.wristControl {
        case .off: SIMD2<Double>.zero
        case .airMouse: airMouseSpeed(sample, elapsed: elapsed)
        case .tilt: tiltSpeed(sample, elapsed: elapsed)
        }
        let movement = speed * settings.wristSpeed * elapsed
        guard sample.time >= pausedUntil, movement != .zero, movement.x.isFinite, movement.y.isFinite else { return nil }
        return movement
    }

    /// Points per second for how fast the forearm swings: around the vertical for x, up and down for
    /// y. Rolling the wrist around the forearm does nothing.
    private mutating func airMouseSpeed(_ sample: WristSample, elapsed: Double) -> SIMD2<Double> {
        let up = -sample.gravity
        let forearm = SIMD3(handIsToTheRight ? 1.0 : -1.0, 0, 0)
        // The horizontal axis across the forearm. It has no direction while the forearm is upright.
        let across = SIMD3(forearm.y * up.z - forearm.z * up.y, forearm.z * up.x - forearm.x * up.z, forearm.x * up.y - forearm.y * up.x)
        let acrossLength = (across * across).sum().squareRoot()
        guard acrossLength > 0.2 else { return .zero }
        let turning = (sample.rotationRate * up).sum()
        let raising = (sample.rotationRate * across).sum() / acrossLength
        let rate = filter.filtered(SIMD2(-turning, -raising), elapsed: elapsed)
        let size = length(rate)
        guard size > Self.restingRate else { return .zero }
        let share = min(max((size - Self.rates.lowerBound) / (Self.rates.upperBound - Self.rates.lowerBound), 0), 1)
        let gain = settings.acceleratesPointer ? 1 + (Self.maximumGain - 1) * share : 1
        // Counted from the edge of the resting rate, so that the pointer sets off without a jump.
        return rate * ((size - Self.restingRate) / size * gain * Self.pointsPerRadian)
    }

    /// Points per second for how far the wrist is from ``neutral``.
    private mutating func tiltSpeed(_ sample: WristSample, elapsed: Double) -> SIMD2<Double> {
        let current = Self.tilt(sample.gravity)
        let neutral = neutral ?? current
        self.neutral = neutral
        let tilt = filter.filtered(current - neutral, elapsed: elapsed)
        let size = length(tilt)
        guard size > Self.tilts.lowerBound else { return .zero }
        let share = min((size - Self.tilts.lowerBound) / (Self.tilts.upperBound - Self.tilts.lowerBound), 1)
        return tilt * (share * share * Self.fullTiltSpeed / size)
    }

    /// How far the display leans to the right and to its bottom edge, in radians.
    private static func tilt(_ gravity: SIMD3<Double>) -> SIMD2<Double> {
        SIMD2(asin(min(max(gravity.x, -1), 1)), asin(min(max(-gravity.y, -1), 1)))
    }
}

/// A One Euro filter (Casiez, Roussel and Vogel, 2012): a low-pass filter that follows slow signals
/// smoothly and fast ones closely, so that tremor goes without the pointer trailing.
struct JitterFilter: Sendable, Hashable {
    /// Hz, for a signal at rest.
    static let minimumCutoff = 1.5
    /// Hz added for each unit the signal changes by in a second.
    static let cutoffSlope = 1.0
    /// Hz, for the signal's own rate of change.
    static let slopeCutoff = 1.0

    private var value: SIMD2<Double>?
    private var slope = SIMD2<Double>.zero

    mutating func filtered(_ raw: SIMD2<Double>, elapsed: Double) -> SIMD2<Double> {
        guard let value, elapsed > 0 else {
            value = raw
            return raw
        }
        slope += ((raw - value) / elapsed - slope) * Self.share(cutoff: Self.slopeCutoff, elapsed)
        let next = value + (raw - value) * Self.share(cutoff: Self.minimumCutoff + Self.cutoffSlope * length(slope), elapsed)
        self.value = next
        return next
    }

    /// How much of the way to the new value one step of `elapsed` seconds goes.
    private static func share(cutoff: Double, _ elapsed: Double) -> Double {
        let x = 2 * Double.pi * cutoff * elapsed
        return x / (x + 1)
    }
}
