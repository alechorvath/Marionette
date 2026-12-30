// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// The state machine that turns one finger on the Watch into pointer input.
///
/// | Gesture | Result |
/// |---|---|
/// | Drag | moves the pointer by the finger's movement |
/// | Tap, double tap | click, double click where the pointer is |
/// | Tap in the corner Settings names | secondary click |
/// | Rest, then move | drag: the button goes down after ``WatchSettings/dragDelay`` and up as the finger lifts |
///
/// With ``WatchSettings/SecondaryClick/touchAndHold``, a finger that rests and lifts is the
/// secondary click, and the button of a drag goes down as the finger starts to move.
///
/// watchOS reports one finger at a time, so there is no two-finger gesture. Every press is followed by
/// exactly one release, whatever is called in between. Positions are points of the trackpad's surface,
/// times are seconds on the clock of the touches.
public struct TrackpadGesture: Sendable, Hashable {
    public enum Feedback: Sendable, Hashable {
        case click
        case secondaryClick
        /// A finger rested long enough to be a secondary click if it lifts, or a drag if it moves.
        case held
        case dragBegan
        case dragEnded
    }

    public enum Effect: Sendable, Hashable {
        case input(WatchInput)
        case feedback(Feedback)
    }

    /// How far a finger may slip as it lands and still tap: it rolls and flattens at first.
    static let landingSlop = 9.0
    /// How long that lasts.
    static let landingDuration = 0.15
    /// How far a finger that has settled moves before the pointer follows. Small, so that small
    /// corrections are possible.
    static let movementSlop = 3.0
    /// The longest a finger rests and still clicks as it lifts.
    static let maximumTapDuration = 0.45
    /// The part of the surface's width and height that is a corner.
    static let cornerShare = SIMD2(0.38, 0.32)

    private struct Finger: Sendable, Hashable {
        var landing: SIMD2<Double>
        var landingTime: Double
        /// Where the finger settled: movement is measured from here.
        var anchor: SIMD2<Double>
        var last: SIMD2<Double>
        var lastTime: Double

        mutating func step(to position: SIMD2<Double>, _ time: Double) {
            last = position
            lastTime = time
        }
    }

    private enum State: Sendable, Hashable {
        case idle
        case resting(Finger)
        case held(Finger)
        case moving(Finger)
        case dragging(Finger)
        /// Its gesture was called off: nothing more comes of this finger.
        case ignoring
    }

    public var settings: WatchSettings
    /// The size of the surface.
    public var surface = SIMD2<Double>.zero
    private var state = State.idle
    private var acceleration = PointerAcceleration()

    public init(settings: WatchSettings = WatchSettings()) {
        self.settings = settings
    }

    public var isTouching: Bool { state != .idle }

    public var isDragging: Bool {
        if case .dragging = state { true } else { false }
    }

    /// When ``advance(to:)`` must be called if the finger does not move before then.
    public var nextDeadline: Double? {
        if case .resting(let finger) = state { finger.landingTime + settings.dragDelay } else { nil }
    }

    // MARK: Touches

    /// A finger is at `position`: it has landed there or moved there.
    public mutating func touch(at position: SIMD2<Double>, time: Double) -> [Effect] {
        var effects = advance(to: time)
        switch state {
        case .idle:
            acceleration = PointerAcceleration()
            state = .resting(Finger(landing: position, landingTime: time, anchor: position, last: position, lastTime: time))

        case .resting(var finger):
            let isLanding = time - finger.landingTime < Self.landingDuration
            if isLanding, length(position - finger.landing) <= Self.landingSlop {
                finger.anchor = position
                finger.step(to: position, time)
                state = .resting(finger)
            } else if !isLanding, length(position - finger.anchor) <= Self.movementSlop {
                finger.step(to: position, time)
                state = .resting(finger)
            } else {
                // A stroke that left the slop while landing was one from the start and counts whole.
                // A settled finger's pointer sets off from where the finger is, without a jump.
                let (from, since) = isLanding ? (finger.landing, finger.landingTime) : (finger.last, finger.lastTime)
                effects.append(movement(position - from, elapsed: time - since))
                finger.step(to: position, time)
                state = .moving(finger)
            }

        case .held(var finger):
            guard length(position - finger.anchor) > Self.movementSlop else { break }
            effects += [.input(.press(.primary)), .feedback(.dragBegan)]
            effects.append(movement(position - finger.last, elapsed: time - finger.lastTime))
            finger.step(to: position, time)
            state = .dragging(finger)

        case .moving(var finger):
            effects.append(movement(position - finger.last, elapsed: time - finger.lastTime))
            finger.step(to: position, time)
            state = .moving(finger)

        case .dragging(var finger):
            effects.append(movement(position - finger.last, elapsed: time - finger.lastTime))
            finger.step(to: position, time)
            state = .dragging(finger)

        case .ignoring:
            break
        }
        return effects
    }

    public mutating func lift(time: Double) -> [Effect] {
        var effects = advance(to: time)
        switch state {
        case .resting(let finger) where time - finger.landingTime <= Self.maximumTapDuration:
            if isSecondaryCorner(finger.landing) {
                effects += [.input(.press(.secondary)), .input(.release), .feedback(.secondaryClick)]
            } else if settings.tapToClick {
                effects += [.input(.press(.primary)), .input(.release), .feedback(.click)]
            }
        case .held:
            effects += [.input(.press(.secondary)), .input(.release), .feedback(.secondaryClick)]
        case .dragging:
            effects += [.input(.release), .feedback(.dragEnded)]
        case .idle, .resting, .moving, .ignoring:
            break
        }
        state = .idle
        return effects
    }

    /// Recognises a finger that has rested for ``WatchSettings/dragDelay``.
    public mutating func advance(to time: Double) -> [Effect] {
        guard case .resting(let finger) = state, let deadline = nextDeadline, time >= deadline else { return [] }
        if settings.secondaryClick == .touchAndHold {
            state = .held(finger)
            return [.feedback(.held)]
        }
        state = .dragging(finger)
        return [.input(.press(.primary)), .feedback(.dragBegan)]
    }

    /// Calls off the gesture in progress and lets go of its button. The finger may still be down: it
    /// does nothing more until it lifts.
    public mutating func cancel() -> [Effect] {
        let wasDragging = isDragging
        if isTouching { state = .ignoring }
        return wasDragging ? [.input(.release)] : []
    }

    // MARK: Output

    private mutating func movement(_ delta: SIMD2<Double>, elapsed: Double) -> Effect {
        let gain = settings.acceleratesPointer
            ? acceleration.gain(distance: length(delta), elapsed: elapsed)
            : PointerAcceleration.steadyGain
        return .input(.move(delta * gain * settings.pointerSpeed, byWrist: false))
    }

    /// Whether a tap at `position` is a secondary click.
    private func isSecondaryCorner(_ position: SIMD2<Double>) -> Bool {
        let corner = surface * Self.cornerShare
        guard corner.x > 0, corner.y > 0, position.y >= surface.y - corner.y else { return false }
        return switch settings.secondaryClick {
        case .bottomRightCorner: position.x >= surface.x - corner.x
        case .bottomLeftCorner: position.x <= corner.x
        case .touchAndHold, .off: false
        }
    }
}

func length(_ vector: SIMD2<Double>) -> Double { (vector * vector).sum().squareRoot() }

/// How much further than the finger the pointer goes.
///
/// A swipe across the Watch is some 150 points and the picture on an open iPhone Duo some 950. Slow
/// movement keeps the finger's own distance, for precision; a fast stroke goes far enough to cross the
/// picture in two.
struct PointerAcceleration: Sendable, Hashable {
    /// Finger speeds, in points per second, below which the gain is 1 and above which it is
    /// ``maximumGain``.
    static let speeds = 50.0...650.0
    static let maximumGain = 5.0
    /// Without acceleration: between the two.
    static let steadyGain = 2.0
    /// How long the speed takes to follow the finger, in seconds. The touches come at uneven
    /// intervals, and the gain would flicker with them. Only the gain is smoothed, never the
    /// movement, so the pointer does not trail.
    static let smoothing = 0.03

    private var speed: Double?

    mutating func gain(distance: Double, elapsed: Double) -> Double {
        guard elapsed > 0 else { return Self.gain(forSpeed: speed ?? 0) }
        let current = distance / elapsed
        let speed = self.speed.map { $0 + (current - $0) * elapsed / (elapsed + Self.smoothing) } ?? current
        self.speed = speed
        return Self.gain(forSpeed: speed)
    }

    static func gain(forSpeed speed: Double) -> Double {
        let share = min(max((speed - speeds.lowerBound) / (speeds.upperBound - speeds.lowerBound), 0), 1)
        return 1 + (maximumGain - 1) * share
    }
}
