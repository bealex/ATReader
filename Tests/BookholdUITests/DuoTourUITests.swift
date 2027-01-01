//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import XCTest

/// TEMPORARY, never committed: walks the app through its screens in step with a script on the host
/// that photographs each one and waits for the device to be unfolded.
final class DuoTourUITests: XCTestCase {
    private static let desk = URL(filePath: "/tmp/duo-tour")

    func testTour() throws {
        let app = XCUIApplication()

        app.launchArguments = [ "-at-ui-test-guest", "-firstBook.offered", "NO", "-at-opening-probe", "YES" ]
        app.launch()

        let cover = app.collectionViews["library.list"].cells.firstMatch.buttons.firstMatch
        let page = app.descendants(matching: .any)["reader.page"]

        // Shut straight after opening, with no page turned.
        open(cover, onto: page)
        hold(page, as: "held-fresh")
    }

    /// Drags the book part shut and holds it there, then lets it go.
    private func hold(_ page: XCUIElement, as stage: String) {
        let from = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let to = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))

        DispatchQueue.global().asyncAfter(deadline: .now() + 2.2) {
            try? stage.write(to: Self.desk.appending(path: "at"), atomically: true, encoding: .utf8)
        }
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 5)
        XCTAssertTrue(page.waitForNonExistence(timeout: 30), "the book stayed open")
    }

    private func open(_ cover: XCUIElement, onto page: XCUIElement) {
        XCTAssertTrue(cover.waitForExistence(timeout: 60), "no book on the shelf")
        Thread.sleep(forTimeInterval: 3)
        cover.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the book never opened")
        waitUntil("drew the page", within: 30) { page.staticTexts.firstMatch.exists || page.exists }
        Thread.sleep(forTimeInterval: 3)
    }

    private func shut(_ page: XCUIElement) {
        let from = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))

        from.press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(page.waitForNonExistence(timeout: 30), "the book stayed open")
    }

    private func openBookPage(of cover: XCUIElement, in app: XCUIApplication) {
        cover.press(forDuration: 1.2)

        let about = app.buttons["Book details"]

        XCTAssertTrue(about.waitForExistence(timeout: 10), "the menu offered no book page")
        about.tap()
        XCTAssertTrue(app.buttons["work.read"].waitForExistence(timeout: 30), "the book page never showed")
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// Says where the tour stands and waits for the host to say go.
    private func hold(_ stage: String, for seconds: TimeInterval = 300) {
        let go = Self.desk.appending(path: "go-\(stage)")

        try? stage.write(to: Self.desk.appending(path: "at"), atomically: true, encoding: .utf8)
        waitUntil("the host photographed \(stage)", within: seconds) {
            FileManager.default.fileExists(atPath: go.path)
        }
    }
}
