import XCTest

final class NavigationTests: XCTestCase {
    @MainActor func testNativeTabsAndWorkspace() {
        let app = XCUIApplication()
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Your desktop workspace"].exists)
        XCTAssertFalse(app.staticTexts["Connection lost. Desktop work may still be running."].exists)
        for title in ["Workspace", "Capture", "Projects", "Activity", "Settings"] {
            XCTAssertTrue(tabs.buttons[title].exists, "Missing native tab: \(title)")
        }
        for title in ["Workspace", "Projects", "Activity", "Settings", "Workspace"] {
            tabs.buttons[title].tap()
            XCTAssertTrue(tabs.buttons[title].isSelected)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Native-\(title)-\(UIDevice.current.systemVersion)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
    @MainActor func testPopulatedComposer() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.launch()
        XCTAssertTrue(app.otherElements["desktop-composer"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Example 1.png, selected"].exists)
        XCTAssertTrue(app.buttons["Example 2.png, not selected"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Populated-composer-\(UIDevice.current.systemVersion)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
