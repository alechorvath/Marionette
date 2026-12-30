// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// How the Apple Watch app works as a trackpad. Kept and changed on the iPhone, which sends it to
/// the Watch.
public struct WatchSettings: Sendable, Hashable, Codable {
    public enum SecondaryClick: String, Sendable, Hashable, Codable, CaseIterable {
        /// A tap in that corner, as a Mac trackpad offers.
        case bottomRightCorner
        case bottomLeftCorner
        /// A finger that stays put and lifts. The button of a drag then goes down as the finger
        /// starts to move, not when the hold is recognised.
        case touchAndHold
        case off
    }

    /// Moving the pointer by moving the wrist, beside the touchscreen.
    public enum WristControl: String, Sendable, Hashable, Codable, CaseIterable {
        case off
        /// The forearm points, as with a laser pointer.
        case airMouse
        /// The wrist tilts, as with a joystick: the further from where it started, the faster.
        case tilt
    }

    public var isEnabled = true
    /// Multiplier for the finger's movement.
    public var pointerSpeed = 1.0
    /// Fast movement carries the pointer further than slow movement over the same distance.
    public var acceleratesPointer = true
    /// Multiplier for the Digital Crown.
    public var scrollSpeed = 1.0
    /// Content follows the finger on the crown.
    public var naturalScrolling = true
    public var tapToClick = true
    /// Seconds a finger stays put before it drags.
    public var dragDelay = 0.5
    public var secondaryClick = SecondaryClick.bottomRightCorner
    public var playsHaptics = true
    public var wristControl = WristControl.off
    /// Multiplier for the wrist's movement.
    public var wristSpeed = 1.0

    /// For every multiplier.
    public static let speedRange = 0.5...3.0
    public static let dragDelayRange = 0.2...1.0

    public init() {}

    /// Takes what it knows and leaves the rest at its default: the Watch app and the iPhone app are
    /// not always the same version.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, or standard: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? standard
        }
        func number(_ key: CodingKeys, in range: ClosedRange<Double>, or standard: Double) -> Double {
            let number = value(key, or: standard)
            return number.isFinite ? min(max(number, range.lowerBound), range.upperBound) : standard
        }
        isEnabled = value(.isEnabled, or: isEnabled)
        pointerSpeed = number(.pointerSpeed, in: Self.speedRange, or: pointerSpeed)
        acceleratesPointer = value(.acceleratesPointer, or: acceleratesPointer)
        scrollSpeed = number(.scrollSpeed, in: Self.speedRange, or: scrollSpeed)
        naturalScrolling = value(.naturalScrolling, or: naturalScrolling)
        tapToClick = value(.tapToClick, or: tapToClick)
        dragDelay = number(.dragDelay, in: Self.dragDelayRange, or: dragDelay)
        secondaryClick = value(.secondaryClick, or: secondaryClick)
        playsHaptics = value(.playsHaptics, or: playsHaptics)
        wristControl = value(.wristControl, or: wristControl)
        wristSpeed = number(.wristSpeed, in: Self.speedRange, or: wristSpeed)
    }
}
