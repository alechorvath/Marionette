// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import WatchLink

@Suite struct WristPointerTests {
    private static let rate = 1.0 / 60
    /// The Watch lies flat, its display up.
    private static let flat = SIMD3(0.0, 0, -1)

    private func pointer(_ control: WatchSettings.WristControl, handIsToTheRight: Bool = true) -> WristPointer {
        var settings = WatchSettings()
        settings.wristControl = control
        return WristPointer(settings: settings, handIsToTheRight: handIsToTheRight)
    }

    /// Where the pointer ends up after the same reading for a while.
    private func travel(
        _ pointer: inout WristPointer, rotation: SIMD3<Double> = .zero, gravity: SIMD3<Double> = flat, from start: Double = 0, for duration: Double = 0.5
    ) -> SIMD2<Double> {
        stride(from: start, to: start + duration, by: Self.rate).reduce(into: .zero) { total, time in
            total += pointer.movement(for: WristSample(rotationRate: rotation, gravity: gravity, time: time)) ?? .zero
        }
    }

    @Test func swingingTheForearmMovesThePointerTheSameWay() {
        // Clockwise seen from above: to the right, on either wrist.
        for right in [true, false] {
            var air = pointer(.airMouse, handIsToTheRight: right)
            let moved = travel(&air, rotation: SIMD3(0, 0, -1))
            #expect(moved.x > 100)
            #expect(abs(moved.y) < 0.001)
        }
    }

    @Test func raisingTheHandMovesThePointerUpOnEitherWrist() {
        // The hand is at the display's right on the left wrist, so its right edge rises: a negative
        // turn around the axis to the display's top. On the right wrist its left edge rises.
        var left = pointer(.airMouse, handIsToTheRight: true)
        var right = pointer(.airMouse, handIsToTheRight: false)
        let up = [travel(&left, rotation: SIMD3(0, -1, 0)), travel(&right, rotation: SIMD3(0, 1, 0))]
        for moved in up {
            #expect(moved.y < -100)
            #expect(abs(moved.x) < 0.001)
        }
    }

    @Test func theDirectionsHoldHoweverTheWristIsRolled() {
        var air = pointer(.airMouse)
        // Rolled by 60° around the forearm. Swinging to the right is still clockwise around the vertical.
        let gravity = SIMD3(0, -sin(Double.pi / 3), -cos(Double.pi / 3))
        let moved = travel(&air, rotation: gravity, gravity: gravity)
        #expect(moved.x > 100)
        #expect(abs(moved.y) < 0.001)
    }

    @Test func rollingTheWristAndTremorMoveNothing() {
        var air = pointer(.airMouse)
        #expect(travel(&air, rotation: SIMD3(2, 0, 0)) == .zero)
        air.recalibrate()
        #expect(travel(&air, rotation: SIMD3(0, 0.02, 0.02)) == .zero)
    }

    @Test func aForearmPointingStraightUpHasNoDirections() {
        var air = pointer(.airMouse)
        #expect(travel(&air, rotation: SIMD3(1, 1, 1), gravity: SIMD3(-1, 0, 0)) == .zero)
    }

    @Test func tiltIsMeasuredFromHowTheWristWasHeld() {
        var tilt = pointer(.tilt)
        let resting = SIMD3(sin(0.4), 0, -cos(0.4))
        #expect(travel(&tilt, gravity: resting) == .zero)
        // 4° more is still at rest.
        #expect(travel(&tilt, gravity: SIMD3(sin(0.47), 0, -cos(0.47)), from: 0.5) == .zero)
        let slow = travel(&tilt, gravity: SIMD3(sin(0.6), 0, -cos(0.6)), from: 1).x
        let fast = travel(&tilt, gravity: SIMD3(sin(0.8), 0, -cos(0.8)), from: 1.5).x
        #expect(slow > 0)
        #expect(fast > 2 * slow)
        // The bottom edge down moves the pointer down.
        tilt.recalibrate()
        _ = travel(&tilt)
        #expect(travel(&tilt, gravity: SIMD3(0, -sin(0.4), -cos(0.4)), from: 0.5).y > 0)
    }

    @Test func aFingerKeepsTheWristFromMovingThePointer() {
        var air = pointer(.airMouse)
        air.pause(until: 1)
        #expect(travel(&air, rotation: SIMD3(0, 0, -1), for: 0.9) == .zero)
        #expect(travel(&air, rotation: SIMD3(0, 0, -1), from: 1.01).x > 0)
    }

    @Test func aGapBetweenSamplesDoesNotFlingThePointer() throws {
        var air = pointer(.airMouse)
        _ = air.movement(for: WristSample(rotationRate: SIMD3(0, 0, -3), gravity: Self.flat, time: 0))
        let moved = air.movement(for: WristSample(rotationRate: SIMD3(0, 0, -3), gravity: Self.flat, time: 20))
        #expect(try #require(moved).x < 250)
    }

    @Test func theFilterTakesTremorAwayAndFollowsAStroke() {
        var filter = JitterFilter()
        var largest = 0.0
        // 10 Hz of tremor.
        for step in 0..<120 {
            let time = Double(step) * Self.rate
            let value = filter.filtered(SIMD2(0.1 * sin(2 * .pi * 10 * time), 0), elapsed: Self.rate)
            if step > 30 { largest = max(largest, abs(value.x)) }
        }
        #expect(largest < 0.05)
        var stroke = JitterFilter()
        _ = stroke.filtered(.zero, elapsed: Self.rate)
        var steps = 0
        while stroke.filtered(SIMD2(3, 0), elapsed: Self.rate).x < 2.4, steps < 60 { steps += 1 }
        #expect(steps < 6, "within a tenth of a second")
    }
}
