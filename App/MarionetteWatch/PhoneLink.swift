// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import os
import WatchConnectivity
import WatchLink

/// The connection to Marionette on the iPhone.
///
/// The iPhone says whether there is a session and how the trackpad is set up; the Watch sends input
/// while there is one. Input is never kept for later: what could not be sent in time is dropped,
/// because a click that arrives late lands somewhere else.
@MainActor
@Observable
final class PhoneLink: NSObject {
    enum Status: Hashable {
        /// Asking for the first time.
        case searching
        case unavailable
        /// There was a session, and the iPhone has stopped answering.
        case lost
        case phone(PhoneStatus)
    }

    private(set) var status = Status.searching {
        didSet { if status != oldValue { onStatusChange?(oldValue, status) } }
    }
    private(set) var settings = WatchSettings()

    @ObservationIgnored var onStatusChange: ((_ old: Status, _ new: Status) -> Void)?
    @ObservationIgnored private var outbox = InputOutbox(stream: .random(in: 0 ... .max))
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var newestState = -Double.infinity
    /// Out of front the app is suspended and the iPhone out of its reach, which is no loss: the
    /// trackpad is still there when the wrist comes up again.
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var roundTrips = RoundTrips()
    private nonisolated static let log = Logger(subsystem: "llc.turing.Marionette", category: "WatchLink")

    /// How long the iPhone has to say what state it is in, in seconds. Asking may have to launch
    /// Marionette there, so each time without an answer the next wait is twice as long, up to
    /// ``longestWait``. An iPhone that comes back into reach is asked at once.
    private static let answerTimeout = 4.0
    private static let longestWait = 60.0

    #if DEBUG
    /// `-MarionetteWatchStatus ready` (or another ``PhoneStatus``, by name): stands in for the
    /// iPhone, and ``sent`` keeps what would have gone to it. For UI tests and screenshots.
    private static let simulatedStatus = UserDefaults.standard.string(forKey: "MarionetteWatchStatus")
    private(set) var sent: [WatchInput] = []
    #endif

    // MARK: Asking

    /// The app came to the front.
    func appear() {
        #if DEBUG
        if let name = Self.simulatedStatus {
            settings.wristControl = UserDefaults.standard.string(forKey: "MarionetteWatchWrist").flatMap(WatchSettings.WristControl.init(rawValue:)) ?? .off
            let named: [String: Status] = [
                "off": .phone(.off), "inactive": .phone(.inactive), "noSession": .phone(.noSession), "connecting": .phone(.connecting),
                "ready": .phone(.ready), "viewOnly": .phone(.viewOnly), "reconnecting": .phone(.reconnecting), "unavailable": .unavailable,
            ]
            status = named[name] ?? .unavailable
            return
        }
        #endif
        isInFront = true
        // Replies to what was sent before are not coming any more.
        restart()
        let session = WCSession.default
        guard session.activationState == .activated else {
            session.delegate = self
            session.activate()
            return
        }
        ask()
    }

    /// Asks the iPhone for its state until it answers.
    private func ask(waiting wait: Double = answerTimeout) {
        asking?.cancel()
        guard isInFront else { return }
        // The iPhone's clock may have been set back.
        newestState = -.infinity
        if WCSession.default.isReachable {
            transmit(.hello) { [weak self] reply in
                // Marionette runs there without a window when the reply is empty.
                if let state = PhoneState(data: reply) { self?.take(state) } else { self?.change(to: .unavailable) }
            } failure: {}
        }
        asking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            change(to: .unavailable)
            ask(waiting: min(wait * 2, Self.longestWait))
        }
    }

    private func take(_ state: PhoneState) {
        guard state.madeAt >= newestState else { return }
        newestState = state.madeAt
        asking?.cancel()
        settings = state.settings
        change(to: .phone(state.status))
    }

    private func change(to new: Status) {
        guard new != status else { return }
        // The status first: what the change calls off must not be sent any more.
        status = new
        restart()
    }

    private func restart() {
        sending?.cancel()
        outbox.restart(stream: .random(in: 0 ... .max))
    }

    /// The app is not in front any more.
    func disappear() {
        isInFront = false
        asking?.cancel()
    }

    // MARK: Sending

    func send(_ input: WatchInput) {
        guard status == .phone(.ready) else { return }
        #if DEBUG
        if Self.simulatedStatus != nil {
            sent.append(input)
            return
        }
        #endif
        outbox.add(input)
        pump()
    }

    /// Sends what is due and comes back for the rest.
    private func pump() {
        sending?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        if let deadline = outbox.replyDeadline, now >= deadline {
            lose()
            return
        }
        while let batch = outbox.nextBatch(at: now) {
            transmit(.input(batch)) { [weak self] reply in
                self?.replied(to: batch, reply)
            } failure: { [weak self] in
                self?.failed(batch)
            }
        }
        guard let next = [outbox.nextDeadline, outbox.replyDeadline].compactMap(\.self).min() else { return }
        sending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next - now))
            guard !Task.isCancelled else { return }
            self?.pump()
        }
    }

    private func replied(to batch: InputBatch, _ reply: Data) {
        guard let duration = outbox.replied(to: batch.sequence, stream: batch.stream, at: ProcessInfo.processInfo.systemUptime) else { return }
        if let summary = roundTrips.add(duration) { Self.log.info("\(summary, privacy: .public)") }
        let status = reply.first.flatMap(PhoneStatus.init(rawValue:))
        guard status != .ready else { return pump() }
        // Without a status, Marionette was started there without a window, and nothing was carried out.
        change(to: status.map(Status.phone) ?? .unavailable)
        ask()
    }

    private func failed(_ batch: InputBatch) {
        guard outbox.replied(to: batch.sequence, stream: batch.stream, at: 0) != nil else { return }
        lose()
    }

    /// Batches may not have arrived.
    private func lose() {
        guard isInFront else { return }
        change(to: .lost)
        ask()
    }

    private func transmit(_ message: WatchMessage, reply: @escaping @MainActor (Data) -> Void, failure: @escaping @MainActor () -> Void) {
        guard let data = message.data else { return }
        // `@Sendable`, because these are called on a queue of WatchConnectivity's: without it they would
        // count as the main actor's and trap there. Then on the main queue rather than in tasks, which
        // need not run in the order they were made.
        WCSession.default.sendMessageData(data) { @Sendable answer in
            DispatchQueue.main.async { reply(answer) }
        } errorHandler: { @Sendable error in
            Self.log.error("Sending failed: \(error.localizedDescription, privacy: .public)")
            DispatchQueue.main.async { failure() }
        }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        // The settings the iPhone sent last, for as long as it does not answer.
        let context = session.receivedApplicationContext[PhoneState.contextKey] as? Data
        DispatchQueue.main.async { [self] in
            if let state = context.flatMap(PhoneState.init(data:)) { settings = state.settings }
            ask()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isReachable = session.isReachable
        DispatchQueue.main.async { [self] in
            if isReachable {
                ask()
            } else if status == .phone(.ready) {
                lose()
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let state = PhoneState(data: messageData) else { return }
        DispatchQueue.main.async { [self] in take(state) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let state = (applicationContext[PhoneState.contextKey] as? Data).flatMap(PhoneState.init(data:)) else { return }
        // It may have waited here for long: the status is only news from an iPhone within reach.
        let isReachable = session.isReachable
        DispatchQueue.main.async { [self] in
            if isReachable { take(state) } else { settings = state.settings }
        }
    }
}

/// How long replies take, for the log.
private struct RoundTrips {
    private var durations: [Double] = []

    /// Returns a line once there are enough to say something.
    mutating func add(_ duration: Double) -> String? {
        durations.append(duration)
        guard durations.count == 200 else { return nil }
        defer { durations = [] }
        let sorted = durations.sorted().map { Int($0 * 1000) }
        return "200 batches: median \(sorted[100]) ms, 95 % within \(sorted[190]) ms, longest \(sorted[199]) ms"
    }
}
