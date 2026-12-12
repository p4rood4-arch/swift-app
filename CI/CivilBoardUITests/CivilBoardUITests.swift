import XCTest

final class CivilBoardUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndShowsInterface() throws {
        let app = XCUIApplication()
        app.launch()

        // Give SwiftUI, the library store, and any first-launch work time to settle.
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if app.state == .runningForeground && app.windows.firstMatch.exists {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        XCTAssertEqual(app.state, .runningForeground, "CivilBoard should stay in the foreground after launch")
        XCTAssertTrue(app.windows.firstMatch.exists, "CivilBoard should show a window after launch")

        // Let the first screen finish rendering before capturing evidence.
        RunLoop.current.run(until: Date().addingTimeInterval(5))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "CivilBoard launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        XCTAssertEqual(app.state, .runningForeground, "CivilBoard should not crash during the launch smoke test")
    }
}
