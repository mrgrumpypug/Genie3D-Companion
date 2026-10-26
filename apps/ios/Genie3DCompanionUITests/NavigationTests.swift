import XCTest

final class NavigationTests: XCTestCase {
    @MainActor func testNativeTabsAndWorkspace() {
        let app = XCUIApplication()
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 20))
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
}
