// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// Input on the Watch waiting to be sent, paced by what the connection carries.
///
/// WatchConnectivity queues every message it is given, and how many it delivers a second varies with
/// the devices and the radio. Sending at a fixed rate would let a queue build up and the pointer trail
/// behind the finger. So only a few batches are on their way at once: while they are, movement adds
/// up into one step, and each reply makes room for the next batch. Presses and releases keep their
/// place among the movements and are never merged.
///
/// Times are seconds on any one monotonic clock.
public struct InputOutbox: Sendable, Hashable {
    public struct Timing: Sendable, Hashable {
        /// Batches on their way at once.
        public var window = 3
        /// Between batches: as often as a display shows the pointer.
        public var minimumInterval = 1.0 / 60
        /// How often the iPhone hears that a button is still held, well within
        /// ``heldButtonTimeout``.
        public var heartbeat = 0.4
        /// Without a reply for this long the connection counts as lost.
        public var replyTimeout = 2.0
        /// The iPhone lets go of a held button when it hears nothing for this long. Shorter would
        /// drop what is being dragged at an ordinary hiccup of the radio.
        public var heldButtonTimeout = 2.0

        public init() {}
    }

    public let timing: Timing
    private var stream: UInt32
    private var nextSequence: UInt32 = 0
    private var waiting: [WatchInput] = []
    /// When each batch on its way was sent, by sequence.
    private var inFlight: [UInt32: Double] = [:]
    private var lastSent = -Double.infinity
    /// A press has been added and its release has not.
    private var holdsButton = false

    public init(stream: UInt32, timing: Timing = Timing()) {
        self.stream = stream
        self.timing = timing
    }

    public mutating func add(_ input: WatchInput) {
        switch (waiting.last, input) {
        case (.move(let earlier, let wrist), .move(let delta, let byWrist)) where wrist == byWrist:
            waiting[waiting.count - 1] = .move(earlier + delta, byWrist: byWrist)
        case (.scroll(let earlier), .scroll(let delta)):
            waiting[waiting.count - 1] = .scroll(earlier + delta)
        default:
            waiting.append(input)
        }
        switch input {
        case .press: holdsButton = true
        case .release: holdsButton = false
        case .move, .scroll, .scrollEnded: break
        }
    }

    /// The next batch, if one is due. Call again until it returns `nil`, then at ``nextDeadline``.
    public mutating func nextBatch(at time: Double) -> InputBatch? {
        guard let due = nextDeadline, time >= due else { return nil }
        let batch = InputBatch(stream: stream, sequence: nextSequence, sentAt: time, inputs: waiting)
        waiting = []
        inFlight[nextSequence] = time
        nextSequence &+= 1
        lastSent = time
        return batch
    }

    /// When ``nextBatch(at:)`` next has something; `nil` while there is nothing to send or the next
    /// reply decides.
    public var nextDeadline: Double? {
        guard inFlight.count < timing.window else { return nil }
        if !waiting.isEmpty { return lastSent + timing.minimumInterval }
        return holdsButton ? lastSent + timing.heartbeat : nil
    }

    /// The reply to a batch came. Returns how long it took, or `nil` for one of an earlier stream.
    @discardableResult
    public mutating func replied(to sequence: UInt32, stream: UInt32, at time: Double) -> Double? {
        guard stream == self.stream else { return nil }
        return inFlight.removeValue(forKey: sequence).map { time - $0 }
    }

    /// When the connection counts as lost, unless a reply comes first.
    public var replyDeadline: Double? {
        inFlight.values.min().map { $0 + timing.replyTimeout }
    }

    /// Drops everything that waits and starts another stream, which has the iPhone let go of whatever
    /// the last one held.
    public mutating func restart(stream: UInt32) {
        self = InputOutbox(stream: stream, timing: timing)
    }
}
