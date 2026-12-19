import UIKit
import XCTest

/// Starts the production scene without the unit-test host's storage and UI bypass.
@MainActor
final class LaunchAndNavigationTests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        return app
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(element)", file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5),
                      "Obstructed \(element)", file: file, line: line)
        element.tap()
    }

    private func tab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        // iPad's floating tab buttons are exposed outside the tabBar accessibility container.
        let standard = app.tabBars.buttons[title].firstMatch
        return standard.exists ? standard : app.buttons[title].firstMatch
    }

    private func snapshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDetailEdgeSwipe() {
        let app = launch(["-setup_wizard_completed_v1", "YES", "-clipboard_link_detection_mode", "off",
                          "-home_shows_leading_video", "YES", "-detail_transition_style", "edgeSwipe"])
        let hero = app.descendants(matching: .any)["home.heroVideo"].firstMatch
        tap(hero)
        XCTAssertTrue(hero.wait(for: \.isHittable, toEqual: false, timeout: 5))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.55))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55))
        edge.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(hero.wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    func testMiniPlayerAfterEdgeSwipe() { verifyMiniPlayer(swipe: true) }
    func testMiniPlayerAfterBackButton() { verifyMiniPlayer(swipe: false) }

    private func verifyMiniPlayer(swipe: Bool) {
        let app = launch(["-setup_wizard_completed_v1", "YES", "-clipboard_link_detection_mode", "off",
                          "-home_shows_leading_video", "YES", "-in_app_mini_player_enabled", "YES",
                          "-detail_transition_style", "edgeSwipe"])
        tap(app.descendants(matching: .any)["home.heroVideo"].firstMatch)
        let pause = app.buttons["Pause"].firstMatch
        let back = app.buttons["player.pageBack"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        snapshot("Playing before return", of: app)
        if swipe {
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.55))
            edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.55)))
        } else {
            back.tap()
        }
        let close = app.buttons["Close mini player"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        snapshot("After return", of: app)
        tap(pause)
        tap(app.buttons["Play"].firstMatch)
        tap(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    func testPadCommentsOpenScrollAndReturn() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip() }
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            device.orientation = orientation
            let app = launch(["-setup_wizard_completed_v1", "YES", "-clipboard_link_detection_mode", "off"])
            app.open(try XCTUnwrap(URL(string: "swiftpili://video/170001")))
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let prompt = springboard.alerts.containing(NSPredicate(format: "label CONTAINS %@", "SwiftPili"))
            let cancel = prompt.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
            if cancel.waitForExistence(timeout: 2) { cancel.tap() }
            let replies = app.buttons["comment.allReplies"].firstMatch
            if !replies.waitForExistence(timeout: 2) {
                let comments = app.buttons["videoDetail.comments"].firstMatch
                tap(comments.exists ? comments : app.buttons["Top Comments"].firstMatch)
            }
            snapshot("Comments", of: app)
            for pass in 0..<2 {
                tap(replies)
                XCTAssertTrue(app.staticTexts["Thread"].firstMatch.waitForExistence(timeout: 8))
                if pass == 1 {
                    let more = app.buttons["More comment actions"].firstMatch
                    tap(more)
                    XCTAssertTrue(app.buttons["Copy Text"].firstMatch.waitForExistence(timeout: 4))
                    app.staticTexts["Thread"].firstMatch.coordinate(withNormalizedOffset: .zero).tap()
                    let list = app.collectionViews.containing(.button, identifier: "More comment actions").firstMatch
                    for _ in 0..<4 { list.swipeUp() }
                    snapshot("Scrolled replies", of: app)
                }
                tap(try XCTUnwrap(app.buttons.matching(identifier: "Back").allElementsBoundByIndex.last))
                XCTAssertTrue(replies.waitForExistence(timeout: 5))
            }
        }
    }

    func testLaunchAndBrowse() {
        let app = launch()
        if app.navigationBars["Setup Wizard"].waitForExistence(timeout: 5) {
            for step in ["Appearance & Layout", "Playback & Experience", "Network & Community"] {
                let header = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", step)).firstMatch
                XCTAssertTrue(header.waitForExistence(timeout: 5))
                snapshot(step, of: app)
                tap(app.buttons["Next"].firstMatch)
            }
            tap(app.buttons["Get Started"].firstMatch)
        }
        for title in ["Home", "Moments", "Live", "Home"] {
            let tab = tab(title, in: app)
            tap(tab)
            XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 5))
            snapshot(title, of: app)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testLargeTextSearch() {
        let app = launch(["-setup_wizard_completed_v1", "YES",
                          "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue])
        tap(tab("Search", in: app))
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Swift")
        XCTAssertEqual(field.value as? String, "Swift")
        snapshot("Search with large text", of: app)
        tap(app.buttons["Clear"].firstMatch)
        XCTAssertNotEqual(field.value as? String, "Swift")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testDownloadLinkAndSettings() throws {
        let app = launch(["-setup_wizard_completed_v1", "YES"])
        app.open(try XCTUnwrap(URL(string: "swiftpili://downloads")))
        XCTAssertTrue(app.navigationBars["Downloads"].firstMatch.waitForExistence(timeout: 12))
        snapshot("Downloads", of: app)
        if app.buttons["ToggleSideBar"].firstMatch.exists {
            tap(app.buttons["ToggleSideBar"].firstMatch)
            XCTAssertTrue(app.staticTexts["Downloads"].firstMatch.waitForExistence(timeout: 5))
            snapshot("Library sidebar", of: app)
        } else {
            tap(tab("Mine", in: app))
            let settings = app.cells.containing(.staticText, identifier: "Settings").firstMatch
            if !settings.waitForExistence(timeout: 2) {
                tap(app.navigationBars["Downloads"].buttons.firstMatch)
            }
            tap(settings)
            XCTAssertTrue(app.navigationBars["Settings"].firstMatch.waitForExistence(timeout: 8))
            snapshot("Settings", of: app)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testPadRotationKeepsSearchDraft() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("This rotation test covers iPad windows.")
        }
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        let app = launch(["-setup_wizard_completed_v1", "YES"])
        tap(tab("Search", in: app))
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Duo")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let expectedShape = NSPredicate { element, _ in
                guard let window = element as? XCUIElement else { return false }
                return (window.frame.width > window.frame.height) == orientation.isLandscape
            }
            let rotated = XCTNSPredicateExpectation(predicate: expectedShape, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 8), .completed)
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(field.value as? String, "Duo")
            XCTAssertTrue(app.frame.contains(field.frame))
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.name = orientation.isLandscape ? "Landscape search" : "Portrait search"
            screen.lifetime = .keepAlways
            add(screen)
        }
    }
}
