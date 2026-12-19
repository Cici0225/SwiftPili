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
