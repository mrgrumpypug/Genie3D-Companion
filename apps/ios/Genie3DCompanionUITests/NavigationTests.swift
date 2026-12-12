import XCTest

final class NavigationTests: XCTestCase {
    @MainActor
    private func waitForShell(in app: XCUIApplication, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.tabBars.firstMatch.exists || app.descendants(matching: .any)["adaptive-split-shell"].firstMatch.exists {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return app.tabBars.firstMatch.exists || app.descendants(matching: .any)["adaptive-split-shell"].firstMatch.exists
    }

    @MainActor
    private func findSidebarSection(_ title: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> XCUIElement {
        let identifier = "nav-\(title.lowercased())"
        let candidates: [XCUIElement] = [
            app.descendants(matching: .any)[identifier].firstMatch,
            app.buttons[title].firstMatch,
            app.staticTexts[title].firstMatch
        ]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for candidate in candidates where candidate.exists {
                return candidate
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return candidates[0]
    }

    @MainActor
    private func navigateToSection(_ title: String, in app: XCUIApplication) {
        XCTAssertTrue(waitForShell(in: app), "App shell did not appear")
        let tabs = app.tabBars.firstMatch
        if tabs.exists {
            XCTAssertTrue(tabs.buttons[title].waitForExistence(timeout: 10), "Missing native tab: \(title)")
            tabs.buttons[title].tap()
            return
        }
        let sidebarItem = findSidebarSection(title, in: app, timeout: 10)
        XCTAssertTrue(sidebarItem.exists, "Missing iPad sidebar item: \(title)")
        sidebarItem.tap()
    }

    @MainActor func testNativeTabsAndWorkspace() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitForShell(in: app))
        XCTAssertTrue(app.buttons["pairing-status-pill"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["disconnected-pairing-toast"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["desktop-composer"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Your desktop workspace"].exists)
        XCTAssertFalse(app.staticTexts["Image to 3D"].exists)
        XCTAssertFalse(app.staticTexts["Connection lost. Desktop work may still be running."].exists)

        let tabs = app.tabBars.firstMatch
        if tabs.exists {
            let drawerBtn = app.buttons["sidebar-drawer-button"]
            XCTAssertTrue(drawerBtn.waitForExistence(timeout: 5), "Missing left sidebar button on iPhone")
            drawerBtn.tap()
            let drawer = app.otherElements["sidebar-drawer"]
            XCTAssertTrue(drawer.waitForExistence(timeout: 5), "Left sidebar drawer did not open")
            XCTAssertTrue(app.buttons["sidebar-new-button"].waitForExistence(timeout: 5), "Missing New button in sidebar")
            XCTAssertTrue(app.buttons["sidebar-search-button"].exists, "Missing Search button in sidebar")
            XCTAssertTrue(app.buttons["sidebar-settings-button"].exists, "Missing Settings button in sidebar")
            let sidebarShot = XCTAttachment(screenshot: app.screenshot())
            sidebarShot.name = "Native-Sidebar-\(UIDevice.current.systemVersion)"
            sidebarShot.lifetime = .keepAlways
            add(sidebarShot)

            let drawerWorkspace = app.buttons["drawer-nav-workspace"]
            XCTAssertTrue(drawerWorkspace.waitForExistence(timeout: 5), "Missing Workspace row in drawer")
            drawerWorkspace.tap()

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
        } else {
            XCTAssertTrue(app.descendants(matching: .any)["adaptive-split-shell"].firstMatch.exists)
            for title in ["Workspace", "Capture", "Projects", "Activity", "Settings"] {
                XCTAssertTrue(findSidebarSection(title, in: app, timeout: 5).exists, "Missing sidebar item: \(title)")
            }
            for title in ["Projects", "Activity", "Settings", "Workspace"] {
                navigateToSection(title, in: app)
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Native-iPad-\(title)-\(UIDevice.current.systemVersion)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor func testPopulatedComposer() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.launch()

        XCTAssertTrue(app.buttons["Example 1.png, selected"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Example 2.png, not selected"].exists)
        XCTAssertTrue(app.buttons["add-input-button"].exists)
        XCTAssertTrue(app.buttons["model-cascade-button"].exists)

        let composer = app.otherElements["desktop-composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        XCTAssertLessThanOrEqual(composer.frame.maxX, window.frame.maxX + 1.0)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Populated-composer-\(UIDevice.current.systemVersion)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testCompactComposerOptionsSheet() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.launch()

        let cascadeButton = app.buttons["model-cascade-button"]
        XCTAssertTrue(cascadeButton.waitForExistence(timeout: 20))
        cascadeButton.tap()

        XCTAssertTrue(app.navigationBars["Options"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Done"].exists)

        let modelPickerExists = app.buttons["composer-model-picker"].waitForExistence(timeout: 5)
            || app.popUpButtons["composer-model-picker"].exists
        XCTAssertTrue(modelPickerExists, "Missing compact Model dropdown picker")

        let modePickerExists = app.buttons["composer-mode-picker"].exists
            || app.popUpButtons["composer-mode-picker"].exists
        XCTAssertTrue(modePickerExists, "Missing compact Mode dropdown picker")

        let viewPicker = app.descendants(matching: .any)["composer-view-picker"].firstMatch
        XCTAssertTrue(viewPicker.exists, "Missing compact View dropdown picker")

        XCTAssertFalse(app.staticTexts["Drill-Down"].exists, "Unnecessary Drill-Down heading must be removed")
        XCTAssertFalse(app.buttons["Instructions"].exists, "Instructions drill-down must be removed")
        XCTAssertFalse(app.staticTexts["Generation Parameters"].exists, "3D Generation Parameters must not appear on Input stage")
        XCTAssertFalse(app.staticTexts["Hunyuan 2.1"].exists, "Hardcoded Hunyuan 2.1 must not appear")

        let optionsShot = XCTAttachment(screenshot: app.screenshot())
        optionsShot.name = "Composer-Options-Sheet-\(UIDevice.current.systemVersion)"
        optionsShot.lifetime = .keepAlways
        add(optionsShot)

        viewPicker.tap()
        let front = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Front", "Front, Look")
        ).firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        front.tap()
        XCTAssertEqual(viewPicker.value as? String, "Front")

        app.buttons["Done"].tap()
        XCTAssertFalse(app.navigationBars["Options"].waitForExistence(timeout: 3))
    }

    @MainActor func testRecentPhotoConsentCanBeDeclined() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.resetAuthorizationStatus(for: .photos)
        app.launch()

        let addInput = app.buttons["add-input-button"]
        XCTAssertTrue(addInput.waitForExistence(timeout: 10))
        addInput.tap()

        let photos = app.buttons["add-input-photos"]
        let camera = app.buttons["add-input-camera"]
        let access = app.buttons["request-recent-photo-access"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        XCTAssertTrue(camera.exists)
        XCTAssertTrue(app.staticTexts["Files"].exists)
        XCTAssertFalse(app.buttons["recent-photo-1"].exists)

        XCTAssertTrue(access.exists)
        access.tap()
        let agreement = app.alerts["Show recent photos?"]
        XCTAssertTrue(agreement.waitForExistence(timeout: 5))
        agreement.buttons["Not now"].tap()
        XCTAssertFalse(agreement.exists)
        XCTAssertTrue(photos.isHittable)
        XCTAssertTrue(camera.isHittable)
        XCTAssertFalse(app.buttons["recent-photo-1"].exists)
        XCTAssertFalse(app.buttons["add-recent-photos"].exists)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Add-Input-Without-Photo-Access-\(UIDevice.current.systemVersion)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testComposerKeyboardDismissesAndStaysHiddenAfterSheet() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.launch()

        let promptField = app.textViews["composer-prompt-field"].exists
            ? app.textViews["composer-prompt-field"]
            : app.textFields["composer-prompt-field"]
        XCTAssertTrue(promptField.waitForExistence(timeout: 20))
        promptField.tap()

        if app.keyboards.firstMatch.waitForExistence(timeout: 3) {
            let doneBtn = app.buttons["keyboard-done-button"]
            if doneBtn.waitForExistence(timeout: 3) {
                doneBtn.tap()
                XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "Keyboard should dismiss on Done")
            }
            promptField.tap()
        }

        let cascadeButton = app.buttons["model-cascade-button"]
        XCTAssertTrue(cascadeButton.waitForExistence(timeout: 5))
        cascadeButton.tap()

        XCTAssertTrue(app.navigationBars["Options"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertFalse(app.navigationBars["Options"].waitForExistence(timeout: 3))

        // Keyboard must not pop back up after dismissing Options sheet
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Keyboard must stay hidden after closing Options sheet")

        let dismissedShot = XCTAttachment(screenshot: app.screenshot())
        dismissedShot.name = "Composer-Keyboard-Dismissed-\(UIDevice.current.systemVersion)"
        dismissedShot.lifetime = .keepAlways
        add(dismissedShot)
    }

    @MainActor func testResultStageAndPreview3DControls() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-result-fixture")
        app.launch()

        XCTAssertTrue(app.otherElements["preview-3d-canvas"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Pitch -15°"].exists)
        XCTAssertTrue(app.buttons["Auto-Level"].exists)
        XCTAssertTrue(app.buttons["Reset"].exists)
        XCTAssertTrue(app.buttons["Textures"].exists)
        XCTAssertTrue(app.buttons["Wireframe"].exists)
        XCTAssertTrue(app.buttons["Spin"].exists)
        XCTAssertTrue(app.buttons["Save GLB"].exists)
    }

    @MainActor func testBuriedOriginalQualitySetting() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertFalse(app.buttons["photo-upload-quality-picker"].exists)

        navigateToSection("Settings", in: app)

        // Buried inside Advanced DisclosureGroup (collapsed by default)
        XCTAssertFalse(app.buttons["photo-upload-quality-picker"].exists)

        let advancedCandidates: [XCUIElement] = [
            app.buttons["advanced-disclosure"].firstMatch,
            app.buttons["Advanced"].firstMatch,
            app.otherElements["advanced-disclosure"].firstMatch
        ]
        var matchedAdvanced: XCUIElement?
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && matchedAdvanced == nil {
            matchedAdvanced = advancedCandidates.first(where: { $0.exists })
            if matchedAdvanced == nil {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
        }
        guard let advanced = matchedAdvanced else {
            XCTFail("Missing Advanced disclosure group in Settings")
            return
        }
        advanced.tap()

        let quality = app.descendants(matching: .any)["photo-upload-quality-picker"].firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 5))
        quality.tap()
        let original = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label CONTAINS[c] %@",
            "upload-quality-original", "Original Quality"
        )).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        original.tap()
        XCTAssertTrue((quality.value as? String)?.contains("Original Quality") == true)
    }

    @MainActor func testWaitingForConnectionQueueItem() {
        let app = XCUIApplication()
        app.launchArguments.append("-transfers-fixture")
        app.launch()

        navigateToSection("Activity", in: app)

        XCTAssertTrue(app.staticTexts["Queued · Waiting for connection"].waitForExistence(timeout: 10))
    }

    @MainActor func testPopulatedSidebarDrawer() {
        let app = XCUIApplication()
        app.launchArguments.append("-sidebar-fixture")
        app.launch()

        XCTAssertTrue(waitForShell(in: app))
        let tabs = app.tabBars.firstMatch
        guard tabs.exists else { return }

        let drawerBtn = app.buttons["sidebar-drawer-button"]
        XCTAssertTrue(drawerBtn.waitForExistence(timeout: 10), "Missing left sidebar button on iPhone")
        drawerBtn.tap()

        let drawer = app.otherElements["sidebar-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 5), "Left sidebar drawer did not open")
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 5), "Missing Pinned section")
        XCTAssertTrue(app.staticTexts["Projects"].exists, "Missing Projects section")
        XCTAssertTrue(app.buttons["sidebar-new-button"].exists, "Missing New button in sidebar")
        XCTAssertTrue(app.buttons["sidebar-search-button"].exists, "Missing Search button in sidebar")
        XCTAssertTrue(app.buttons["sidebar-settings-button"].exists, "Missing Settings button in sidebar")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Populated-Sidebar-\(UIDevice.current.systemVersion)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testQRScannerModalOpensAndDismissesWithoutCrash() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitForShell(in: app))
        let pairBtn = app.buttons["pairing-status-pill"]
        XCTAssertTrue(pairBtn.waitForExistence(timeout: 10))
        pairBtn.tap()

        let scanBtn = app.buttons["scan-pairing-qr-button"]
        XCTAssertTrue(scanBtn.waitForExistence(timeout: 10), "Missing Scan Pairing QR Code button")
        scanBtn.tap()

        let scannerModal = app.otherElements["qr-scanner-modal"]
        XCTAssertTrue(scannerModal.waitForExistence(timeout: 10), "QR scanner modal did not appear")

        let scannerShot = XCTAttachment(screenshot: app.screenshot())
        scannerShot.name = "QR-Scanner-\(UIDevice.current.systemVersion)"
        scannerShot.lifetime = .keepAlways
        add(scannerShot)

        let dismissBtn = app.buttons["qr-scanner-dismiss-button"]
        XCTAssertTrue(dismissBtn.waitForExistence(timeout: 5), "Missing QR scanner dismiss button")
        dismissBtn.tap()

        XCTAssertTrue(scanBtn.waitForExistence(timeout: 5), "Pairing sheet did not return after dismissing scanner")
    }

    @MainActor func testTransferQueuePauseAndClearControls() {
        let app = XCUIApplication()
        app.launchArguments.append("-transfers-fixture")
        app.launch()

        navigateToSection("Activity", in: app)
        XCTAssertTrue(app.staticTexts["Queued · Waiting for connection"].waitForExistence(timeout: 10))

        let pauseResumeBtn = app.buttons["transfers-pause-resume-button"]
        XCTAssertTrue(pauseResumeBtn.waitForExistence(timeout: 5), "Missing Pause/Resume button in Activity")
        let clearBtn = app.buttons["transfers-clear-queue-button"]
        XCTAssertTrue(clearBtn.exists, "Missing Clear Queue button in Activity")

        let activityShot = XCTAttachment(screenshot: app.screenshot())
        activityShot.name = "Activity-Queue-Controls-\(UIDevice.current.systemVersion)"
        activityShot.lifetime = .keepAlways
        add(activityShot)

        pauseResumeBtn.tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 5), "Queue item did not pause")

        clearBtn.tap()
        XCTAssertTrue(app.staticTexts["No Transfers in Queue"].waitForExistence(timeout: 5), "Queue did not clear")
    }

    @MainActor func testMiniPlayerQueuePauseAndClearControls() {
        let app = XCUIApplication()
        app.launchArguments.append("-transfers-fixture")
        app.launch()

        XCTAssertTrue(waitForShell(in: app))
        let toggleBtn = app.buttons["mini-player-toggle-button"]
        XCTAssertTrue(toggleBtn.waitForExistence(timeout: 10), "Mini-player did not appear")
        toggleBtn.tap()

        let pauseBtn = app.buttons["mini-player-pause-all"]
        XCTAssertTrue(pauseBtn.waitForExistence(timeout: 5), "Missing mini-player Pause button")
        let clearBtn = app.buttons["mini-player-clear-queue"]
        XCTAssertTrue(clearBtn.exists, "Missing mini-player Clear Queue button")

        let miniPlayerShot = XCTAttachment(screenshot: app.screenshot())
        miniPlayerShot.name = "MiniPlayer-Queue-Controls-\(UIDevice.current.systemVersion)"
        miniPlayerShot.lifetime = .keepAlways
        add(miniPlayerShot)

        pauseBtn.tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 5), "Mini-player item did not pause")

        clearBtn.tap()
        XCTAssertFalse(app.otherElements["generation-mini-player"].waitForExistence(timeout: 2), "Mini-player should hide after clearing queue")
    }

    @MainActor func testCaptureStagesBeforeSendingAndCanDiscard() {
        let app = XCUIApplication()
        app.launchArguments.append("-capture-fixture")
        app.launch()

        navigateToSection("Capture", in: app)

        XCTAssertTrue(app.buttons["capture-auto-toggle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Auto: OFF"].waitForExistence(timeout: 5), "Auto-shutter should default OFF")

        let sendBtn = app.buttons["capture-send-button"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 5), "Missing Send staged photos button")

        let captureShot = XCTAttachment(screenshot: app.screenshot())
        captureShot.name = "Capture-Staged-\(UIDevice.current.systemVersion)"
        captureShot.lifetime = .keepAlways
        add(captureShot)

        let reviewBtn = app.buttons["capture-review-button"]
        XCTAssertTrue(reviewBtn.exists, "Missing Review staged photos button")
        reviewBtn.tap()

        let discardAllBtn = app.buttons["capture-discard-all-button"]
        XCTAssertTrue(discardAllBtn.waitForExistence(timeout: 5), "Missing Discard All button in review sheet")

        let reviewShot = XCTAttachment(screenshot: app.screenshot())
        reviewShot.name = "Capture-Review-Sheet-\(UIDevice.current.systemVersion)"
        reviewShot.lifetime = .keepAlways
        add(reviewShot)

        discardAllBtn.tap()
        XCTAssertFalse(app.buttons["capture-send-button"].waitForExistence(timeout: 3), "Send button should disappear after discarding staged photos")
    }

    @MainActor func testPairingConfirmationHeroCard() {
        let app = XCUIApplication()
        app.launchArguments.append("-pairing-confirm-fixture")
        app.launch()

        XCTAssertTrue(waitForShell(in: app))
        let pairBtn = app.buttons["pairing-status-pill"]
        XCTAssertTrue(pairBtn.waitForExistence(timeout: 10))
        pairBtn.tap()

        let verificationCode = app.staticTexts["pairing-verification-code"]
        XCTAssertTrue(verificationCode.waitForExistence(timeout: 10), "Missing hero 6-digit verification code")
        XCTAssertEqual(verificationCode.label, "842999")
        XCTAssertFalse(app.buttons["scan-pairing-qr-button"].exists, "Scan button must be hidden during confirmation")
        XCTAssertFalse(app.staticTexts["Manual LAN Setup"].exists, "Manual LAN Setup must be hidden during confirmation")

        let confirmShot = XCTAttachment(screenshot: app.screenshot())
        confirmShot.name = "Pairing-Confirm-\(UIDevice.current.systemVersion)"
        confirmShot.lifetime = .keepAlways
        add(confirmShot)

        let cancelBtn = app.buttons["pairing-cancel-button"]
        XCTAssertTrue(cancelBtn.waitForExistence(timeout: 5), "Missing Cancel button on confirmation card")
        cancelBtn.tap()

        let scanBtn = app.buttons["scan-pairing-qr-button"]
        XCTAssertTrue(scanBtn.waitForExistence(timeout: 5), "Pairing entry screen did not return after Cancel")

        let idleShot = XCTAttachment(screenshot: app.screenshot())
        idleShot.name = "Pairing-Idle-\(UIDevice.current.systemVersion)"
        idleShot.lifetime = .keepAlways
        add(idleShot)
    }

    @MainActor func testComposerPromptEnablesSendWithoutSavePrompt() {
        let app = XCUIApplication()
        app.launchArguments.append("-workspace-ui-fixture")
        app.launch()

        let composer = app.otherElements["desktop-composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10), "Missing desktop-composer")

        let sendBtn = app.buttons["composer-send-button"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 5), "Missing composer-send-button")
        XCTAssertFalse(sendBtn.isEnabled, "Send button should start disabled when prompt is empty and fixture action is disabled")

        let promptField = app.textViews["composer-prompt-field"].exists
            ? app.textViews["composer-prompt-field"]
            : app.textFields["composer-prompt-field"]
        XCTAssertTrue(promptField.waitForExistence(timeout: 5), "Missing composer-prompt-field")
        promptField.tap()
        promptField.typeText("Retro ceramic robot")

        XCTAssertFalse(app.buttons["Save prompt"].exists, "Save prompt button must be removed")
        XCTAssertFalse(app.staticTexts["Unsaved changes"].exists, "Unsaved changes label must be removed")
        XCTAssertTrue(sendBtn.isEnabled, "Send button should become enabled right away after typing a prompt")

        let readyShot = XCTAttachment(screenshot: app.screenshot())
        readyShot.name = "Composer-Ready-To-Send-\(UIDevice.current.systemVersion)"
        readyShot.lifetime = .keepAlways
        add(readyShot)
    }
}
