// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import WatchLink

/// A 40 mm Watch, with a finger on it.
private struct Trackpad {
    var gesture: TrackpadGesture
    var effects: [TrackpadGesture.Effect] = []

    init(_ change: (inout WatchSettings) -> Void = { _ in }) {
        var settings = WatchSettings()
        change(&settings)
        gesture = TrackpadGesture(settings: settings)
        gesture.surface = SIMD2(162, 197)
    }

    mutating func touch(_ x: Double, _ y: Double, at time: Double) { effects += gesture.touch(at: SIMD2(x, y), time: time) }
    mutating func lift(at time: Double) { effects += gesture.lift(time: time) }
    mutating func wait(until time: Double) { effects += gesture.advance(to: time) }

    var inputs: [WatchInput] { effects.compactMap { if case .input(let input) = $0 { input } else { nil } } }
    var feedback: [TrackpadGesture.Feedback] { effects.compactMap { if case .feedback(let feedback) = $0 { feedback } else { nil } } }
    var buttons: [WatchInput] { inputs.filter { if case .move = $0 { false } else { true } } }
    var travel: SIMD2<Double> {
        inputs.reduce(into: .zero) { if case .move(let delta, _) = $1 { $0 += delta } }
    }
}

@Suite struct TrackpadGestureTests {
    @Test func aTapClicksWithoutMovingThePointer() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        // A finger rolls as it lands.
        pad.touch(84, 95, at: 0.05)
        pad.touch(85, 96, at: 0.17)
        pad.lift(at: 0.2)
        #expect(pad.inputs == [.press(.primary), .release])
        #expect(pad.feedback == [.click])
    }

    @Test func aDoubleTapIsTwoClicksInOnePlace() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        pad.lift(at: 0.08)
        pad.touch(95, 70, at: 0.2)
        pad.lift(at: 0.28)
        #expect(pad.inputs == [.press(.primary), .release, .press(.primary), .release])
    }

    @Test func aDragMovesThePointerAndClicksNothing() {
        var pad = Trackpad()
        for step in 0...10 { pad.touch(20 + Double(step) * 10, 90, at: Double(step) * 0.016) }
        pad.lift(at: 0.18)
        #expect(pad.buttons.isEmpty)
        #expect(pad.feedback.isEmpty)
        #expect(pad.travel.x > 200, "a fast stroke goes further than the finger's 100 points")
        #expect(pad.travel.y == 0)
    }

    @Test func aSlowMovementKeepsTheFingersDistance() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        // 20 points per second.
        for step in 1...20 { pad.touch(80 + Double(step), 90, at: 0.2 + Double(step) * 0.05) }
        #expect(abs(pad.travel.x - 17) < 0.001, "all but the three points it takes to set off")
    }

    @Test func settingOffDoesNotJump() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        pad.touch(82, 90, at: 0.3)
        pad.touch(83.5, 90, at: 0.35)
        #expect(pad.travel.x == 1.5)
    }

    @Test func pointerSpeedScalesTheMovement() {
        func travel(_ speed: Double) -> Double {
            var pad = Trackpad { $0.pointerSpeed = speed }
            for step in 0...10 { pad.touch(20 + Double(step) * 10, 90, at: Double(step) * 0.016) }
            return pad.travel.x
        }
        #expect(abs(travel(2) - 2 * travel(1)) < 0.001)
    }

    @Test func withoutAccelerationTheGainIsTheSameAtEverySpeed() {
        func travel(over duration: Double) -> Double {
            var pad = Trackpad { $0.acceleratesPointer = false }
            for step in 0...10 { pad.touch(20 + Double(step) * 10, 90, at: Double(step) / 10 * duration) }
            return pad.travel.x
        }
        #expect(abs(travel(over: 0.14) - travel(over: 0.1)) < 0.001)
    }

    @Test func aFingerThatRestsDragsUntilItLifts() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        #expect(pad.gesture.nextDeadline == 0.5)
        pad.wait(until: 0.49)
        #expect(pad.effects.isEmpty)
        pad.wait(until: 0.5)
        #expect(pad.inputs == [.press(.primary)])
        #expect(pad.gesture.isDragging)
        pad.touch(100, 90, at: 0.6)
        pad.lift(at: 0.7)
        #expect(pad.buttons == [.press(.primary), .release])
        #expect(pad.travel.x > 0)
        #expect(pad.feedback == [.dragBegan, .dragEnded])
    }

    /// The timer may run after the touch that follows it.
    @Test func aRestIsRecognisedByTheNextTouchWhenTheTimerIsLate() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        pad.touch(110, 90, at: 0.6)
        #expect(pad.inputs.first == .press(.primary))
        #expect(pad.gesture.isDragging)
    }

    @Test func aFingerThatIsMovingNeverStartsADrag() {
        var pad = Trackpad()
        for step in 0...5 { pad.touch(20 + Double(step) * 10, 90, at: Double(step) * 0.016) }
        #expect(pad.gesture.nextDeadline == nil)
        pad.wait(until: 5)
        pad.touch(71, 90, at: 5.1)
        pad.lift(at: 5.2)
        #expect(pad.buttons.isEmpty)
    }

    @Test func theDragDelayIsTheOneInSettings() {
        var pad = Trackpad { $0.dragDelay = 0.25 }
        pad.touch(80, 90, at: 0)
        pad.wait(until: 0.25)
        #expect(pad.gesture.isDragging)
    }

    /// A finger that rested longer than a tap and less than a long drag delay was only resting.
    @Test func aLongRestIsNoClick() {
        var pad = Trackpad { $0.dragDelay = 1 }
        pad.touch(80, 90, at: 0)
        pad.lift(at: 0.8)
        #expect(pad.effects.isEmpty)
    }

    @Test func withoutTapToClickARestStillPresses() {
        var pad = Trackpad { $0.tapToClick = false }
        pad.touch(80, 90, at: 0)
        pad.lift(at: 0.1)
        #expect(pad.effects.isEmpty)
        pad.touch(80, 90, at: 1)
        pad.wait(until: 1.5)
        pad.lift(at: 1.6)
        #expect(pad.inputs == [.press(.primary), .release])
    }

    @Test(arguments: [
        (WatchSettings.SecondaryClick.bottomRightCorner, SIMD2(150.0, 185.0)),
        (.bottomLeftCorner, SIMD2(10.0, 185.0)),
    ])
    func aTapInTheCornerIsASecondaryClick(_ choice: WatchSettings.SecondaryClick, _ corner: SIMD2<Double>) {
        var pad = Trackpad { $0.secondaryClick = choice }
        pad.touch(corner.x, corner.y, at: 0)
        pad.lift(at: 0.1)
        #expect(pad.inputs == [.press(.secondary), .release])
        #expect(pad.feedback == [.secondaryClick])
        // The other corner clicks.
        pad.effects = []
        pad.touch(162 - corner.x, corner.y, at: 1)
        pad.lift(at: 1.1)
        #expect(pad.inputs == [.press(.primary), .release])
    }

    @Test func movingAndDraggingFromTheCornerAreAsAnywhere() {
        var pad = Trackpad()
        for step in 0...5 { pad.touch(150 - Double(step) * 10, 185, at: Double(step) * 0.016) }
        pad.lift(at: 0.1)
        #expect(pad.buttons.isEmpty)
        pad.touch(150, 185, at: 1)
        pad.wait(until: 1.5)
        #expect(pad.buttons == [.press(.primary)])
    }

    @Test func touchAndHoldIsASecondaryClickOrADrag() {
        var pad = Trackpad { $0.secondaryClick = .touchAndHold }
        pad.touch(80, 90, at: 0)
        pad.wait(until: 0.5)
        #expect(pad.inputs.isEmpty, "nothing is pressed until it is clear which it is")
        pad.lift(at: 0.7)
        #expect(pad.inputs == [.press(.secondary), .release])

        pad.effects = []
        pad.touch(80, 90, at: 1)
        pad.wait(until: 1.5)
        pad.touch(100, 90, at: 1.6)
        pad.lift(at: 1.7)
        #expect(pad.buttons == [.press(.primary), .release])
        #expect(pad.inputs.first == .press(.primary), "the button goes down where the pointer was")
    }

    @Test func aGestureCalledOffLetsGoAndTheFingerDoesNothingMore() {
        var pad = Trackpad()
        pad.touch(80, 90, at: 0)
        pad.wait(until: 0.5)
        #expect(pad.gesture.cancel() == [.input(.release)])
        #expect(pad.gesture.cancel().isEmpty)
        pad.effects = []
        pad.touch(120, 90, at: 0.6)
        pad.wait(until: 3)
        pad.lift(at: 3.1)
        #expect(pad.effects.isEmpty)
        pad.touch(80, 90, at: 4)
        pad.lift(at: 4.1)
        #expect(pad.inputs == [.press(.primary), .release])
    }

    @Test func whateverHappensEveryPressIsReleased() {
        var generator = SeededGenerator(state: 7)
        for _ in 0..<400 {
            var pad = Trackpad {
                $0.secondaryClick = WatchSettings.SecondaryClick.allCases.randomElement(using: &generator)!
                $0.tapToClick = .random(using: &generator)
                $0.dragDelay = .random(in: 0.2...1, using: &generator)
            }
            var time = 0.0
            for _ in 0..<60 {
                time += .random(in: 0...0.4, using: &generator)
                switch Int.random(in: 0..<8, using: &generator) {
                case 0...3: pad.touch(.random(in: -5...170, using: &generator), .random(in: -5...200, using: &generator), at: time)
                case 4, 5: pad.lift(at: time)
                case 6: pad.wait(until: time)
                default: pad.effects += pad.gesture.cancel()
                }
                #expect(pad.gesture.isDragging == (pad.buttons.last == .press(.primary)))
            }
            pad.lift(at: time + 2)
            for (index, input) in pad.buttons.enumerated() {
                #expect((input == .release) == (index % 2 == 1))
            }
            #expect(pad.buttons.count.isMultiple(of: 2))
        }
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    /// SplitMix64.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
