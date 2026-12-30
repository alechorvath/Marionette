// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MarionetteKit
import Observation
import WatchConnectivity
import WatchLink

/// Carries messages between Marionette on Apple Watch and ``WatchTrackpad``.
@MainActor
@Observable
final class WatchConnection: NSObject {
    static let shared = WatchConnection()

    enum State: Hashable {
        case notPaired
        case notInstalled
        /// The Watch is out of reach, or Marionette is not open on it.
        case notConnected
        case connected
    }

    private(set) var state = State.notConnected

    @ObservationIgnored private var trackpad: WatchTrackpad?
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Not on iPad, which pairs with no Watch.
    static var isSupported: Bool { WCSession.isSupported() }

    func activate() {
        guard Self.isSupported else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Answers the Watch from now on, and tells it of every change.
    func start(_ trackpad: WatchTrackpad) {
        guard Self.isSupported else { return }
        self.trackpad = trackpad
        updates = Task { [weak self] in
            for await _ in Observations({ [trackpad.status.rawValue: trackpad.settings] }) { self?.tell() }
        }
    }

    private func tell() {
        let session = WCSession.default
        guard let data = trackpad?.state.data, session.activationState == .activated, session.isWatchAppInstalled else { return }
        try? session.updateApplicationContext([PhoneState.contextKey: data])
        // The context alone can take a while.
        if session.isReachable { session.sendMessageData(data, replyHandler: nil) }
    }

    private func sessionChanged() {
        let session = WCSession.default
        let wasConnected = state == .connected
        state = if !session.isPaired {
            .notPaired
        } else if !session.isWatchAppInstalled {
            .notInstalled
        } else {
            session.isReachable ? .connected : .notConnected
        }
        if wasConnected, state != .connected { trackpad?.connectionLost() }
        if !wasConnected { tell() }
    }

    private func reply(to message: Data) -> Data {
        // Without a window yet there is nothing to control, and an empty reply says so.
        trackpad?.reply(to: message) ?? Data()
    }
}

extension WatchConnection: WCSessionDelegate {
    // These come on a queue of WatchConnectivity's own, in order. The main queue keeps that order,
    // which tasks need not.

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        DispatchQueue.main.async { self.sessionChanged() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The person changed to another Watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sessionChanged() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sessionChanged() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        // WatchConnectivity takes the reply on any thread.
        nonisolated(unsafe) let replyHandler = replyHandler
        DispatchQueue.main.async { replyHandler(self.reply(to: messageData)) }
    }
}
