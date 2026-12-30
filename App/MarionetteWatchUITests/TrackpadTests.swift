// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Real touches and turns of the crown on the trackpad. The iPhone is stood in for: what would be
/// sent to it is the trackpad's accessibility value.
@MainActor
final class TrackpadTests: XCTestCase {
    private var app: XCUIApplication!
    private var trackpad: XCUIElement { app.descendants(matching: .any)["trackpad"] }

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ status: String, _ more: String...) {
        app.launchArguments = ["-MarionetteWatchStatus", status] + more
        app.launch()
    }

    private func sent(_ expectation: @escaping (String) -> Bool, _ message: String) {
        let predicate = NSPredicate { [self] _, _ in MainActor.assumeIsolated { expectation(trackpad.value as? String ?? "") } }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 5)
        XCTAssertEqual(result, .completed, "\(message): \(trackpad.value ?? "nothing")")
    }

    private func count(_ what: String, in text: String) -> Int { text.components(separatedBy: what).count - 1 }

    func testTapsClick() {
        launch("ready")
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10))
        trackpad.tap()
        sent({ self.count("press", in: $0) == 1 && self.count("release", in: $0) == 1 && $0.contains("primary") }, "one click")
        trackpad.doubleTap()
        sent({ self.count("press", in: $0) == 3 && self.count("release", in: $0) == 3 }, "two more")
        XCTAssertFalse((trackpad.value as? String ?? "").contains("secondary"))
        trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
        sent({ self.count("secondary", in: $0) == 1 }, "a secondary click in the corner")
    }

    func testSlidingMovesAndHoldingDrags() {
        launch("ready")
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10))
        let start = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
        let end = trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0, thenDragTo: end)
        sent({ $0.contains("move") }, "movement")
        XCTAssertFalse((trackpad.value as? String ?? "").contains("press"), "a slide presses nothing")
        start.press(forDuration: 1, thenDragTo: end)
        sent({ self.count("press", in: $0) == 1 && $0.hasSuffix("release]") }, "a drag that is let go of")
    }

    func testTheCrownScrolls() {
        launch("ready")
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10))
        XCUIDevice.shared.rotateDigitalCrown(delta: 1)
        sent({ $0.contains("scroll(") && $0.hasSuffix("scrollEnded]") }, "a scroll that ends")
    }

    func testEveryStatusSaysWhatToDo() {
        for status in ["off", "inactive", "noSession", "connecting", "viewOnly", "reconnecting", "unavailable", "ready"] {
            launch(status)
            let element = status == "ready" ? trackpad : app.descendants(matching: .any)["status"]
            XCTAssertTrue(element.waitForExistence(timeout: 10), status)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "watch-\(status)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
    }
}
