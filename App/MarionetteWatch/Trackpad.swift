// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreMotion
import Observation
import SwiftUI
import WatchKit
import WatchLink

/// Runs the gestures, the crown and the wrist, sends what they come to and plays the haptics.
@MainActor
@Observable
final class Trackpad {
    let link: PhoneLink
    private(set) var isDragging = false
    /// The wrist is moving the pointer. Never without being asked: the arm that wears the Watch is
    /// also typing.
    private(set) var isWristActive = false

    @ObservationIgnored private var gesture = TrackpadGesture()
    /// When the finger that is down landed.
    @ObservationIgnored private var landed: Date?
    /// When the last touch event happened, on its own clock, and when it came, on ``uptime``.
    @ObservationIgnored private var lastEvent = (time: 0.0, arrival: 0.0)
    @ObservationIgnored private var holdTimer: Task<Void, Never>?
    @ObservationIgnored private var isScrolling = false
    @ObservationIgnored private var motion = CMMotionManager()
    @ObservationIgnored private var wrist = WristPointer(settings: WatchSettings(), handIsToTheRight: true)

    /// How long the wrist stays out of it after a finger lifts, in seconds: the tap shakes the Watch.
    private static let settlingTime = 0.25
    private static let motionInterval = 1.0 / 60

    init(link: PhoneLink) {
        self.link = link
        link.onStatusChange = { [weak self] old, new in self?.statusChanged(from: old, to: new) }
    }

    private func statusChanged(from old: PhoneLink.Status, to new: PhoneLink.Status) {
        if old == .phone(.ready) {
            letGo()
            // The trackpad leaves the display, and with it whatever would say that the finger lifted.
            landed = nil
            run(gesture.lift(time: eventTime))
        }
        switch new {
        case .phone(.ready): play(.success)
        // Not when the session was closed: whoever did that knows.
        case .lost, .phone(.reconnecting): play(.failure)
        default: break
        }
    }

    /// The app is not in front any more.
    func stop() {
        letGo()
        link.disappear()
    }

    /// Lets go of everything. The finger may still be down.
    private func letGo() {
        run(gesture.cancel())
        crownRested()
        setWristActive(false)
    }

    // MARK: Touches

    func touch(at location: CGPoint, on surface: CGSize, time: Date) {
        if landed == nil { landed = time }
        lastEvent = (time.timeIntervalSinceReferenceDate, Self.uptime)
        gesture.settings = link.settings
        gesture.surface = SIMD2(surface.width, surface.height)
        run(gesture.touch(at: SIMD2(location.x, location.y), time: lastEvent.time))
    }

    func lift(time: Date) {
        landed = nil
        run(gesture.lift(time: time.timeIntervalSinceReferenceDate))
    }

    /// The finger that landed then is gone. It has lifted already unless the system took it away, and
    /// the next one may have landed since.
    func touchEnded(landed: Date) {
        guard landed == self.landed else { return }
        self.landed = nil
        run(gesture.cancel())
        run(gesture.lift(time: eventTime))
    }

    /// Now, on the clock of the touches. Its zero is not documented: on watchOS it is when the Watch
    /// started, not that of `Date`.
    private var eventTime: Double { lastEvent.time + Self.uptime - lastEvent.arrival }
    private static var uptime: Double { ProcessInfo.processInfo.systemUptime }

    private func run(_ effects: [TrackpadGesture.Effect]) {
        for effect in effects {
            switch effect {
            case .input(let input): link.send(input)
            case .feedback(let feedback): play(haptic(for: feedback))
            }
        }
        if isDragging != gesture.isDragging { isDragging = gesture.isDragging }
        holdTimer?.cancel()
        guard let deadline = gesture.nextDeadline else { return }
        holdTimer = Task { [weak self, eventTime] in
            try? await Task.sleep(for: .seconds(deadline - eventTime))
            guard let self, !Task.isCancelled else { return }
            run(gesture.advance(to: max(deadline, self.eventTime)))
        }
    }

    // MARK: Digital Crown

    func crownTurned(by distance: Double) {
        guard distance != 0 else { return }
        isScrolling = true
        link.send(.scroll(distance))
    }

    func crownRested() {
        guard isScrolling else { return }
        isScrolling = false
        link.send(.scrollEnded)
    }

    // MARK: Wrist

    func setWristActive(_ active: Bool) {
        let active = active && link.settings.wristControl != .off && motion.isDeviceMotionAvailable
        guard active != isWristActive else { return }
        isWristActive = active
        guard active else {
            motion.stopDeviceMotionUpdates()
            return
        }
        play(.click)
        wrist = WristPointer(settings: link.settings, handIsToTheRight: WKInterfaceDevice.current().wristLocation == .left)
        motion.deviceMotionUpdateInterval = Self.motionInterval
        motion.startDeviceMotionUpdates(to: .main) { [weak self] reading, _ in
            guard let reading else { return }
            let sample = WristSample(
                rotationRate: SIMD3(reading.rotationRate.x, reading.rotationRate.y, reading.rotationRate.z),
                gravity: SIMD3(reading.gravity.x, reading.gravity.y, reading.gravity.z),
                time: reading.timestamp
            )
            MainActor.assumeIsolated { self?.wristMoved(sample) }
        }
    }

    private func wristMoved(_ sample: WristSample) {
        guard isWristActive else { return }
        if link.settings.wristControl != wrist.settings.wristControl {
            // Another way of moving was chosen on the iPhone, or none.
            setWristActive(false)
            return
        }
        wrist.settings = link.settings
        if gesture.isTouching { wrist.pause(until: sample.time + Self.settlingTime) }
        if let movement = wrist.movement(for: sample) { link.send(.move(movement, byWrist: true)) }
    }

    // MARK: Haptics

    private func haptic(for feedback: TrackpadGesture.Feedback) -> WKHapticType {
        switch feedback {
        case .click, .secondaryClick, .held: .click
        case .dragBegan: .directionUp
        case .dragEnded: .directionDown
        }
    }

    private func play(_ haptic: WKHapticType) {
        if link.settings.playsHaptics { WKInterfaceDevice.current().play(haptic) }
    }
}
