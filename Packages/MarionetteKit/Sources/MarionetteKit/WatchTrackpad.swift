// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation
import RemoteDesktopCore
import RemoteDesktopInteraction
public import WatchLink

/// The iPhone's side of the trackpad on Apple Watch: what the Watch is told, and what becomes of its
/// input in the session on screen.
///
/// Nothing the Watch presses can stay pressed. It lets go when the Watch says so, when messages were
/// lost, when the session or the app stops taking input, when the connection drops, and at the latest
/// when nothing has been heard for ``InputOutbox/Timing/heldButtonTimeout``.
@MainActor
@Observable
public final class WatchTrackpad {
    public var settings: WatchSettings {
        didSet {
            guard settings != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(settings), forKey: Self.defaultsKey)
            if !settings.isEnabled { letGo() }
        }
    }

    @ObservationIgnored private let sessions: SessionStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: any AppClock
    /// The session that was sent the Watch's last input, and may hold a button for it.
    @ObservationIgnored private weak var controlled: SessionModel?
    @ObservationIgnored private var holdsButton = false
    @ObservationIgnored private var isScrolling = false
    /// The batch expected next.
    @ObservationIgnored private var expected: (stream: UInt32, sequence: UInt32)?
    /// The shortest a batch of the stream took. The clocks of the two devices have different zeros,
    /// so only the difference to it means anything.
    @ObservationIgnored private var shortestTransit = 0.0
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    private static let defaultsKey = "watchSettings"
    /// After a key on a hardware keyboard, for this long in seconds, the wrist is typing rather than
    /// pointing.
    static let typingPause = 0.6
    /// View points scrolled by one unit of the crown.
    static let scrollStep = 1.0
    /// The longest single step, in view points: far more than a finger covers between two batches.
    private static let longestStep = 4000.0

    public init(sessions: SessionStore, defaults: UserDefaults, clock: any AppClock) {
        self.sessions = sessions
        self.defaults = defaults
        self.clock = clock
        settings = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(WatchSettings.self, from: $0) } ?? WatchSettings()
    }

    // MARK: What the Watch is told

    public var status: PhoneStatus {
        guard settings.isEnabled else { return .off }
        guard sessions.isActive else { return .inactive }
        guard let session = sessions.presented else { return .noSession }
        return switch session.phase {
        case .connecting: .connecting
        case .connected: session.acceptsInput ? .ready : .viewOnly
        case .reconnecting: .reconnecting
        case .failed, .ended, .closed: .noSession
        }
    }

    public var state: PhoneState {
        PhoneState(status: status, settings: settings, madeAt: clock.now.timeIntervalSince1970)
    }

    // MARK: What the Watch sends

    /// Carries out a message from the Watch and returns the reply to it, empty when the message is
    /// not one this version knows.
    public func reply(to data: Data) -> Data {
        switch WatchMessage(data: data) {
        case .hello:
            return state.data ?? Data()
        case .input(let batch):
            receive(batch)
            return Data([status.rawValue])
        case nil:
            return Data()
        }
    }

    /// The Watch cannot be reached any more.
    public func connectionLost() {
        letGo()
    }

    private func receive(_ batch: InputBatch) {
        let transit = clock.uptime - batch.sentAt
        if let expected, batch.stream == expected.stream {
            guard batch.sequence >= expected.sequence else { return }
            // What was lost may have been a release.
            if batch.sequence > expected.sequence { letGo() }
            shortestTransit = min(shortestTransit, transit)
        } else {
            letGo()
            shortestTransit = transit
        }
        expected = (batch.stream, batch.sequence &+ 1)
        // The Watch has given up on it, and the pointer may be over something else by now.
        guard transit - shortestTransit < InputOutbox.Timing().replyTimeout else { return letGo() }

        let session = status == .ready ? sessions.presented : nil
        if session !== controlled { letGo() }
        guard let session else { return }
        controlled = session
        for input in batch.inputs { carryOut(input, in: session) }
        watch()
    }

    private func carryOut(_ input: WatchInput, in session: SessionModel) {
        switch input {
        case .move(let delta, let byWrist):
            if byWrist, clock.uptime - session.lastHardwareKeyTime < Self.typingPause { return }
            guard let step = Self.step(delta) else { return }
            session.watchMoved(by: step)
        case .press(let button):
            holdsButton = true
            session.watchButtons(button == .primary ? .primary : .secondary)
        case .release:
            holdsButton = false
            session.watchButtons([])
        case .scroll(let turned):
            // Natural is as the Watch's own lists scroll: turning the crown up moves the content up.
            let distance = turned * settings.scrollSpeed * Self.scrollStep * (settings.naturalScrolling ? -1 : 1)
            guard let step = Self.step(SIMD2(0, distance)) else { return }
            session.watchScrolled(by: step, phase: isScrolling ? .changed : .began)
            isScrolling = true
        case .scrollEnded:
            guard isScrolling else { return }
            isScrolling = false
            session.watchScrolled(by: .zero, phase: .ended)
        }
    }

    private static func step(_ delta: SIMD2<Double>) -> ViewVector? {
        guard delta.x.isFinite, delta.y.isFinite else { return nil }
        let limited = delta.clamped(lowerBound: SIMD2(repeating: -longestStep), upperBound: SIMD2(repeating: longestStep))
        return ViewVector(dx: limited.x, dy: limited.y)
    }

    /// While something is held, waits for the Watch to say so again.
    private func watch() {
        watchdog?.cancel()
        guard holdsButton || isScrolling else { return }
        let clock = clock
        watchdog = Task { [weak self] in
            try? await clock.sleep(for: .seconds(InputOutbox.Timing().heldButtonTimeout))
            guard !Task.isCancelled else { return }
            self?.letGo()
        }
    }

    private func letGo() {
        watchdog?.cancel()
        holdsButton = false
        isScrolling = false
        controlled?.releaseWatchInput()
        controlled = nil
    }
}
