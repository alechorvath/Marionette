// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
import WatchLink
@testable import MarionetteKit

@MainActor
@Suite struct WatchTrackpadTests {
    /// A connected session on screen, and the Watch's side of it.
    @MainActor
    private struct Setup {
        let store: SessionStore
        let model: SessionModel
        let trackpad: WatchTrackpad
        let remote: SimulatedSession
        let defaults: UserDefaults

        init(_ scenario: SimulationScenario = fastScenario(), observeOnly: Bool = false, clock: any AppClock = SystemClock()) async throws {
            var fixture = try Fixture([scenario])
            fixture.clock = clock
            fixture.computer.observeOnly = observeOnly
            let made = try await fixture.connectedModel()
            model = made
            store = SessionStore { fatalError("the session is made by the fixture") }
            store.applicationDidBecomeActive()
            store.presented = made
            defaults = fixture.defaults
            trackpad = WatchTrackpad(sessions: store, defaults: defaults, clock: clock)
            remote = fixture.backend.sessions[0]
            made.uiState.pointer = PixelPoint(x: 100, y: 100)
        }

        var pointerEvents: [PointerEvent] { remote.receivedInput.compactMap(\.pointer) }
        var scrolls: [ScrollEvent] { remote.receivedInput.compactMap { if case .scroll(let event) = $0 { event } else { nil } } }

        /// `delay`: how long it was on its way, in seconds.
        @discardableResult
        func send(_ inputs: [WatchInput], _ sequence: UInt32, stream: UInt32 = 1, delay: Double = 0) -> PhoneStatus? {
            let sentAt = ProcessInfo.processInfo.systemUptime - delay
            let message = WatchMessage.input(InputBatch(stream: stream, sequence: sequence, sentAt: sentAt, inputs: inputs))
            return trackpad.reply(to: message.data!).first.flatMap(PhoneStatus.init(rawValue:))
        }
    }

    @Test func movementIsRelativeAndFollowsTheZoom() async throws {
        let setup = try await Setup()
        let scale = setup.model.uiState.viewport.scale
        #expect(setup.send([.move(SIMD2(10, -5), byWrist: false)], 0) == .ready)
        try await waitUntil { !setup.pointerEvents.isEmpty }
        let position = try #require(setup.pointerEvents.last).position
        #expect(abs(position.x - (100 + 10 / scale)) < 0.001)
        #expect(abs(position.y - (100 - 5 / scale)) < 0.001)
    }

    @Test func aClickPressesAndReleasesWhereThePointerIs() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary), .release, .press(.secondary), .release], 0)
        try await waitUntil { setup.pointerEvents.count >= 4 }
        #expect(setup.pointerEvents.map(\.buttons).drop { $0.isEmpty } == [.primary, [], .secondary, []])
        #expect(setup.pointerEvents.allSatisfy { abs($0.position.x - 100) < 0.001 && abs($0.position.y - 100) < 0.001 })
    }

    @Test func aDragHoldsTheButtonWhileItMoves() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.send([.move(SIMD2(8, 0), byWrist: false)], 1)
        setup.send([.move(SIMD2(8, 0), byWrist: false), .release], 2)
        try await waitUntil { setup.pointerEvents.last?.buttons.isEmpty == true && setup.pointerEvents.count > 3 }
        let held = setup.pointerEvents.filter { $0.buttons == .primary }
        #expect(held.count == 3)
        #expect(held.last!.position.x > held.first!.position.x)
    }

    @Test(arguments: [true, false])
    func theCrownScrollsInBalancedPhases(natural: Bool) async throws {
        let setup = try await Setup()
        setup.trackpad.settings.naturalScrolling = natural
        setup.send([.scroll(4)], 0)
        setup.send([.scroll(4)], 1)
        setup.send([.scrollEnded, .scrollEnded], 2)
        try await waitUntil { setup.scrolls.count >= 3 }
        #expect(setup.scrolls.map(\.phase) == [.began, .changed, .ended])
        // Natural: turning up moves the content up.
        #expect((setup.scrolls[0].deltaY < 0) == natural)
    }

    // MARK: Nothing stays pressed

    @Test func aLostBatchLetsGo() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        // Batch 1, with the release, never came.
        setup.send([.move(SIMD2(5, 0), byWrist: false)], 2)
        try await waitUntil { setup.pointerEvents.last?.buttons.isEmpty == true && setup.pointerEvents.count >= 3 }
        #expect(!setup.model.holdsAnyButton)
    }

    @Test func anotherStreamLetsGo() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.send([], 0, stream: 2)
        #expect(!setup.model.holdsAnyButton)
    }

    @Test func aBatchThatArrivesTwiceCountsOnce() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.send([.release], 1)
        setup.send([.press(.primary)], 0)
        #expect(!setup.model.holdsAnyButton)
    }

    @Test func aClickThatWasHeldUpIsDropped() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.send([.release, .press(.secondary), .release], 1, delay: 3)
        #expect(!setup.model.holdsAnyButton)
        setup.send([.press(.primary), .release], 2, delay: 1)
        try await waitUntil { setup.pointerEvents.filter { $0.buttons == .primary }.count == 2 }
        #expect(!setup.pointerEvents.contains { $0.buttons == .secondary })
    }

    @Test func aWatchOutOfReachLetsGo() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary), .scroll(3)], 0)
        #expect(setup.model.holdsAnyButton)
        setup.trackpad.connectionLost()
        #expect(!setup.model.holdsAnyButton)
        try await waitUntil { setup.scrolls.last?.phase == .cancelled }
    }

    @Test func aWatchThatGoesQuietLetsGoAndOneThatHoldsOnDoesNot() async throws {
        let setup = try await Setup(clock: HastyClock(factor: 10))
        setup.send([.press(.primary)], 0)
        for sequence in 1...8 as ClosedRange<UInt32> {
            try await Task.sleep(for: .milliseconds(30))
            setup.send([], sequence)
        }
        #expect(setup.model.holdsAnyButton, "8 heartbeats took longer than the timeout and were still heard")
        try await waitUntil { !setup.model.holdsAnyButton }
    }

    @Test func leavingTheAppLetsGoAndTheWatchIsTold() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.store.applicationWillResignActive()
        setup.model.sceneDidResignActive()
        #expect(!setup.model.holdsAnyButton)
        #expect(setup.send([.move(SIMD2(5, 0), byWrist: false)], 1) == .inactive)
        #expect(setup.remote.receivedInput.last == .releaseAll)
    }

    @Test func closingTheSessionOrTurningTheWatchOffLetsGo() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.store.presented = nil
        #expect(setup.send([], 1) == .noSession)
        #expect(!setup.model.holdsAnyButton)

        setup.store.presented = setup.model
        setup.send([.press(.primary)], 2)
        #expect(setup.model.holdsAnyButton)
        setup.trackpad.settings.isEnabled = false
        #expect(!setup.model.holdsAnyButton)
        #expect(setup.send([.press(.primary)], 3) == .off)
        #expect(!setup.model.holdsAnyButton)
    }

    // MARK: Together with other input

    @Test func aDragOnTheWatchGoesOnWhileAMouseMoves() async throws {
        let setup = try await Setup()
        setup.send([.press(.primary)], 0)
        setup.model.pointerMoved(to: ViewPoint(x: 200, y: 150))
        try await waitUntil { setup.pointerEvents.count >= 2 }
        #expect(setup.pointerEvents.last?.buttons == .primary)
        setup.model.pointerButtons(.secondary, at: ViewPoint(x: 200, y: 150))
        setup.send([.release], 1)
        try await waitUntil { setup.pointerEvents.last?.buttons == .secondary }
        setup.model.pointerButtons([], at: ViewPoint(x: 200, y: 150))
        try await waitUntil { setup.pointerEvents.last?.buttons.isEmpty == true }
    }

    @Test func theWristIsIgnoredWhileTypingAndAFingerIsNot() async throws {
        let setup = try await Setup()
        setup.model.keyDown(.space, source: .hardware)
        setup.send([.move(SIMD2(10, 0), byWrist: true)], 0)
        #expect(setup.model.uiState.pointer.x == 100)
        setup.send([.move(SIMD2(10, 0), byWrist: false)], 1)
        #expect(setup.model.uiState.pointer.x > 100)
    }

    // MARK: Status and settings

    @Test func statusFollowsTheSession() async throws {
        let setup = try await Setup()
        #expect(setup.trackpad.status == .ready)
        setup.store.presented = nil
        #expect(setup.trackpad.status == .noSession)
        setup.store.applicationWillResignActive()
        #expect(setup.trackpad.status == .inactive)
        setup.trackpad.settings.isEnabled = false
        #expect(setup.trackpad.status == .off)
    }

    @Test func anObservedComputerTakesNoInput() async throws {
        let setup = try await Setup(observeOnly: true)
        #expect(setup.send([.press(.primary)], 0) == .viewOnly)
        #expect(setup.pointerEvents.isEmpty)
    }

    @Test func settingsAreKeptAndSentInTheReplyToHello() async throws {
        let setup = try await Setup()
        setup.trackpad.settings.pointerSpeed = 1.5
        setup.trackpad.settings.secondaryClick = .touchAndHold
        let reopened = WatchTrackpad(sessions: setup.store, defaults: setup.defaults, clock: SystemClock())
        #expect(reopened.settings == setup.trackpad.settings)
        let state = PhoneState(data: reopened.reply(to: WatchMessage.hello.data!))
        #expect(state?.settings == setup.trackpad.settings)
        #expect(state?.status == .ready)
    }

    @Test func whatIsNoMessageGetsAnEmptyReply() async throws {
        let setup = try await Setup()
        #expect(setup.trackpad.reply(to: Data("{}".utf8)).isEmpty)
        #expect(setup.trackpad.reply(to: Data()).isEmpty)
    }

    /// Everything between the finger and the remote machine but the radio.
    @Test func aGestureArrivesWholeThroughTheOutbox() async throws {
        let setup = try await Setup()
        var gesture = TrackpadGesture()
        gesture.surface = SIMD2(162, 197)
        var outbox = InputOutbox(stream: 7)
        var effects = gesture.touch(at: SIMD2(60, 60), time: 0)
        effects += gesture.advance(to: 0.6)
        for step in 1...20 { effects += gesture.touch(at: SIMD2(60 + Double(step) * 2, 60), time: 0.6 + Double(step) / 60) }
        effects += gesture.lift(time: 1)
        for case .input(let input) in effects { outbox.add(input) }
        let due = outbox.nextBatch(at: 0)
        let batch = try #require(due)
        #expect(setup.trackpad.reply(to: WatchMessage.input(batch).data!) == Data([PhoneStatus.ready.rawValue]))
        try await waitUntil { setup.pointerEvents.last?.buttons.isEmpty == true && setup.pointerEvents.count >= 3 }
        #expect(setup.pointerEvents.map(\.buttons).drop { $0.isEmpty }.first == .primary)
        #expect(setup.model.uiState.pointer.x > 100)
    }
}

/// Sleeps are `factor` times as short.
private struct HastyClock: AppClock {
    let factor: Double
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }

    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration / factor)
    }
}
