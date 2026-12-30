// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// One step of input from the Watch.
public enum WatchInput: Sendable, Hashable, Codable {
    public enum Button: String, Sendable, Hashable, Codable {
        case primary
        case secondary
    }

    /// Moves the pointer by this many points of the picture on the iPhone, x to the right and y down.
    /// `byWrist` when the wrist moved it and not a finger.
    case move(SIMD2<Double>, byWrist: Bool)
    /// A button goes down and stays down until ``release``.
    case press(Button)
    case release
    /// The Digital Crown turned this far, in the points SwiftUI counts it in; positive is up.
    case scroll(Double)
    /// The crown came to rest.
    case scrollEnded
}

/// What the Watch sends in one message: input in the order it happened.
public struct InputBatch: Sendable, Hashable, Codable {
    /// Names an unbroken run of batches. The Watch starts another when batches may have been lost.
    public var stream: UInt32
    /// Counts the batches of a stream from 0.
    public var sequence: UInt32
    /// In seconds on the Watch's own clock. Compared within a stream, it shows a batch that was held up.
    public var sentAt: Double
    /// Empty when the Watch only says that it still holds a button.
    public var inputs: [WatchInput]

    public init(stream: UInt32, sequence: UInt32, sentAt: Double, inputs: [WatchInput]) {
        self.stream = stream
        self.sequence = sequence
        self.sentAt = sentAt
        self.inputs = inputs
    }
}

/// A message from the Watch to the iPhone.
public enum WatchMessage: LinkMessage, Hashable {
    /// Asks for the ``PhoneState``, which is the reply.
    case hello
    /// The reply is the ``PhoneStatus`` as one byte.
    case input(InputBatch)
}

/// Whether the iPhone has a session for the Watch to control.
public enum PhoneStatus: UInt8, Sendable, Hashable, Codable {
    /// Settings has Apple Watch turned off.
    case off
    /// Marionette is not in front on the iPhone.
    case inactive
    case noSession
    case connecting
    case ready
    /// The session is with a computer that is only observed.
    case viewOnly
    /// The connection to the computer dropped and is being made again.
    case reconnecting
}

/// Everything the Watch needs to know of the iPhone, sent whenever it changes.
public struct PhoneState: LinkMessage, Hashable {
    public var status: PhoneStatus
    public var settings: WatchSettings
    /// When it was made, in seconds since 1970. It travels by two routes, so an older one can
    /// arrive after a newer one.
    public var madeAt: Double

    /// Its key in WatchConnectivity's application context, which keeps the last state for a Watch
    /// that is not listening.
    public static let contextKey = "state"

    public init(status: PhoneStatus, settings: WatchSettings, madeAt: Double) {
        self.status = status
        self.settings = settings
        self.madeAt = madeAt
    }
}

// MARK: - Coding

/// What is sent whole between the two apps, as JSON.
public protocol LinkMessage: Sendable, Codable {}

extension LinkMessage {
    /// As it is sent, or `nil` when it holds a number that is not finite.
    public var data: Data? { try? JSONEncoder().encode(self) }

    /// The message in `data`, or `nil` when it is not one.
    public init?(data: Data) {
        // A batch is a few hundred bytes.
        guard data.count <= 16_384, let message = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = message
    }
}
