// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Testing
@testable import WatchLink

@Suite struct InputOutboxTests {
    @Test func movementAddsUpWhileItWaitsAndKeepsItsPlaceAmongPresses() {
        var outbox = InputOutbox(stream: 1)
        outbox.add(.move(SIMD2(1, 2), byWrist: false))
        outbox.add(.move(SIMD2(3, 4), byWrist: false))
        outbox.add(.press(.primary))
        outbox.add(.move(SIMD2(5, 0), byWrist: false))
        outbox.add(.move(SIMD2(5, 0), byWrist: false))
        outbox.add(.release)
        outbox.add(.move(SIMD2(1, 0), byWrist: false))
        outbox.add(.scroll(2))
        outbox.add(.scroll(3))
        let batch = outbox.nextBatch(at: 0)
        #expect(batch == InputBatch(stream: 1, sequence: 0, sentAt: 0, inputs: [
            .move(SIMD2(4, 6), byWrist: false), .press(.primary), .move(SIMD2(10, 0), byWrist: false), .release,
            .move(SIMD2(1, 0), byWrist: false), .scroll(5),
        ]))
        #expect(outbox.nextBatch(at: 1) == nil)
    }

    @Test func theWristsMovementIsKeptApartFromTheFingers() {
        var outbox = InputOutbox(stream: 1)
        outbox.add(.move(SIMD2(1, 0), byWrist: false))
        outbox.add(.move(SIMD2(1, 0), byWrist: true))
        #expect(outbox.nextBatch(at: 0)?.inputs.count == 2)
    }

    @Test func batchesGoNoFasterThanTheRepliesCome() {
        var outbox = InputOutbox(stream: 1)
        var time = 0.0
        for _ in 0..<outbox.timing.window {
            outbox.add(.move(SIMD2(1, 0), byWrist: false))
            #expect(outbox.nextBatch(at: time) != nil)
            time += 0.02
        }
        for _ in 0..<50 { outbox.add(.move(SIMD2(1, 0), byWrist: false)) }
        #expect(outbox.nextDeadline == nil)
        #expect(outbox.nextBatch(at: time) == nil)
        #expect(outbox.replied(to: 0, stream: 1, at: 0.08) == 0.08)
        #expect(outbox.nextBatch(at: time)?.inputs == [.move(SIMD2(50, 0), byWrist: false)])
    }

    @Test func batchesAreAFrameApart() {
        var outbox = InputOutbox(stream: 1)
        outbox.add(.scroll(1))
        #expect(outbox.nextBatch(at: 10) != nil)
        outbox.add(.scroll(1))
        #expect(outbox.nextBatch(at: 10.01) == nil)
        #expect(outbox.nextDeadline == 10 + 1.0 / 60)
        #expect(outbox.nextBatch(at: 10.02) != nil)
    }

    @Test func aHeldButtonIsSaidAgainAndAgain() throws {
        var outbox = InputOutbox(stream: 1)
        outbox.add(.press(.primary))
        #expect(outbox.nextBatch(at: 0) != nil)
        outbox.replied(to: 0, stream: 1, at: 0.05)
        let deadline = try #require(outbox.nextDeadline)
        #expect(deadline < outbox.timing.heldButtonTimeout / 2)
        #expect(outbox.nextBatch(at: deadline)?.inputs == [])
        outbox.add(.release)
        #expect(outbox.nextBatch(at: 1)?.inputs == [.release])
        #expect(outbox.nextDeadline == nil)
    }

    @Test func withoutAReplyTheConnectionIsLostAndAnotherStreamBegins() {
        var outbox = InputOutbox(stream: 1)
        outbox.add(.press(.primary))
        #expect(outbox.replyDeadline == nil)
        #expect(outbox.nextBatch(at: 5) != nil)
        #expect(outbox.replyDeadline == 7)
        outbox.add(.move(SIMD2(9, 9), byWrist: false))
        outbox.restart(stream: 2)
        #expect(outbox.replyDeadline == nil)
        #expect(outbox.nextDeadline == nil, "nothing is held and nothing waits")
        outbox.add(.scrollEnded)
        #expect(outbox.nextBatch(at: 8) == InputBatch(stream: 2, sequence: 0, sentAt: 8, inputs: [.scrollEnded]))
        #expect(outbox.replied(to: 0, stream: 1, at: 9) == nil, "a late reply to the stream before")
        #expect(outbox.replyDeadline == 10)
    }
}

@Suite struct MessageTests {
    @Test func messagesSurviveTheJourney() throws {
        let batch = InputBatch(stream: .max, sequence: 3, sentAt: 2.5, inputs: [
            .move(SIMD2(1.5, -2), byWrist: true), .press(.secondary), .release, .scroll(-4), .scrollEnded,
        ])
        for message in [WatchMessage.hello, .input(batch)] {
            #expect(WatchMessage(data: try #require(message.data)) == message)
        }
        var settings = WatchSettings()
        settings.secondaryClick = .touchAndHold
        settings.wristControl = .tilt
        settings.dragDelay = 0.75
        let state = PhoneState(status: .ready, settings: settings, madeAt: 12.5)
        #expect(PhoneState(data: try #require(state.data)) == state)
    }

    @Test func whatIsNoMessageIsRefused() {
        #expect(WatchMessage(data: .init()) == nil)
        #expect(WatchMessage(data: .init("{\"input\":3}".utf8)) == nil)
        #expect(WatchMessage(data: .init(repeating: 0x20, count: 20_000)) == nil)
        #expect(WatchMessage.input(InputBatch(stream: 0, sequence: 0, sentAt: 0, inputs: [.scroll(.nan)])).data == nil)
    }

    /// The iPhone app and the Watch app may be different versions.
    @Test func settingsTakeWhatTheyKnow() throws {
        let json = #"{"pointerSpeed":99,"dragDelay":-1,"secondaryClick":"threeFingers","tapToClick":false,"later":true}"#
        let settings = try #require(PhoneState(data: .init(#"{"status":4,"madeAt":1,"settings":\#(json)}"#.utf8))).settings
        var expected = WatchSettings()
        expected.pointerSpeed = WatchSettings.speedRange.upperBound
        expected.dragDelay = WatchSettings.dragDelayRange.lowerBound
        expected.tapToClick = false
        #expect(settings == expected)
    }
}
