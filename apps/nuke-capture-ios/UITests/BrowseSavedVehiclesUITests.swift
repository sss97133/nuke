import XCTest

final class BrowseSavedVehiclesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Save is in the vehicle's shared action rail and, after scrolling, its
    /// native actions menu. Neither route may change which vehicle is being saved.
    private func profileSave(in app: XCUIApplication) -> XCUIElement {
        let save = app.buttons["vehicle.save"].firstMatch
        for _ in 0..<5 {
            if waitForHittable(save, timeout: 2) { return save }
            let reveal = app.buttons["vehicle.reveal-controls"]
            if reveal.exists, reveal.isHittable { reveal.tap() }
            let actions = app.buttons["vehicle.actions-menu"].firstMatch
            if actions.exists, actions.isHittable {
                actions.tap()
                if waitForHittable(save, timeout: 2) { return save }
            }
            // The shared action rail is below the hero. At the top, swiping
            // downward cannot reveal it and never exposes the compact menu.
            app.swipeUp()
        }
        XCTFail("The current vehicle's Save action was not reachable", file: #filePath, line: #line)
        return save
    }

    private func openCard(_ persona: String, paging: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", persona]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "saved-vehicles"]
        if paging { app.launchEnvironment["NUKE_FIXTURE_SAVED_PAGING"] = "1" }
        app.launch()
        let save = app.buttons["Save to collection"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        waitForHittable(save)
        for _ in 0..<4 where !save.isHittable { app.swipeUp(); waitForHittable(save, timeout: 2) }
        XCTAssertTrue(save.isHittable)
        save.tap()
        return app
    }

    func testUnconfirmedSaveRetriesIntoOneVehicleAndCanBeRemoved() {
        let app = openCard("client")
        let retry = app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
        retry.tap()
        let view = app.buttons["View saved vehicles"]
        XCTAssertTrue(view.waitForExistence(timeout: 10))
        view.tap()
        let vehicle = app.buttons["saved.vehicle.00000000-0000-4000-8000-00000000c001"]
        XCTAssertTrue(vehicle.waitForExistence(timeout: 10))
        XCTAssertTrue(vehicle.label.contains("Fixture Coupe"))
        XCTAssertTrue(waitForHittable(vehicle, timeout: 10))
        vehicle.press(forDuration: 1.2)
        let remove = app.buttons["Remove from saved vehicles"]
        // A long press can be lost while a slow CI simulator is busy (PR #5102, run 49830650457: the app took
        // about 10 s to go idle after the press and no menu opened). Press once more, then the same assertion.
        if !waitForHittable(remove, timeout: 10), !remove.exists, waitForHittable(vehicle, timeout: 5) {
            vehicle.press(forDuration: 1.2)
        }
        XCTAssertTrue(waitForHittable(remove, timeout: 10))
        remove.tap()
        XCTAssertTrue(app.staticTexts["No saved vehicles"].waitForExistence(timeout: 10))
        XCTAssertFalse(vehicle.exists)
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Save to collection"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
    }

    func testSavingACohortVehicleKeepsTheOriginalCollection() {
        let app = openCard("client")
        let retry = app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15)); retry.tap()
        let viewSaved = app.buttons["View saved vehicles"]
        XCTAssertTrue(viewSaved.waitForExistence(timeout: 15)); viewSaved.tap()
        let original = app.buttons["saved.vehicle.00000000-0000-4000-8000-00000000c001"]
        XCTAssertTrue(original.waitForExistence(timeout: 15)); original.tap()
        waitForVehicleIdentity(app, year: 1973, make: "Fixture", model: "Coupe")
        let cohort = app.buttons["vehicle.title.cohort"]
        XCTAssertTrue(cohort.waitForExistence(timeout: 15), app.debugDescription); cohort.tap()
        let comp = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Coupe Touring")).firstMatch
        for _ in 0..<5 where !comp.isHittable { app.swipeUp() }
        XCTAssertTrue(comp.isHittable, app.debugDescription); comp.tap()
        let save = profileSave(in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 15), app.debugDescription); save.tap()
        XCTAssertTrue(viewSaved.waitForExistence(timeout: 15), app.debugDescription); viewSaved.tap()
        XCTAssertTrue(original.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["saved.vehicle.00000000-0000-4000-8000-00000000c002"].exists)
        app.navigationBars["Saved vehicles"].buttons.element(boundBy: 0).tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons["Cohort"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Cohort"].waitForExistence(timeout: 15))
    }

    func testLoadMoreContinuesPastThirtyTwoSavedVehiclesWithTheSameTimestamp() {
        let app = openCard("client", paging: true)
        let retry = app.buttons["Retry save"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15)); retry.tap()
        let viewSaved = app.buttons["View saved vehicles"]
        XCTAssertTrue(viewSaved.waitForExistence(timeout: 15)); viewSaved.tap()
        let more = app.buttons["Load more vehicles"]
        for _ in 0..<16 where !more.isHittable { app.swipeUp() }
        XCTAssertTrue(more.isHittable, app.debugDescription); more.tap()
        let last = app.buttons["saved.vehicle.00000000-0000-4000-8000-00000000c120"]
        for _ in 0..<3 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable, app.debugDescription)
        XCTAssertFalse(more.exists)
    }

    func testPushedVehicleInCalendarSheetPresentsSave() {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "explore", "NUKE_FIXTURE_SCENARIO": "saved-vehicles"]
        app.launch()
        func tap(_ button: XCUIElement) {
            for _ in 0..<5 {
                if button.waitForExistence(timeout: 2), button.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(button.isHittable, app.debugDescription)
            button.tap()
        }
        tap(app.buttons["explore.sections"].firstMatch)
        tap(app.buttons["Auctions"].firstMatch)
        tap(app.buttons["Calendar"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture sale")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1973 Fixture Coupe")).firstMatch)
        tap(profileSave(in: app))
        XCTAssertTrue(app.buttons["Sign in to save"].waitForExistence(timeout: 10))
    }

    func testSignedOutSaveOffersSignInForThisVehicle() {
        let app = openCard("visitor")
        XCTAssertTrue(app.buttons["Sign in to save"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["View saved vehicles"].exists)
        app.buttons["Done"].tap()
        let log = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertEqual(log.label, "no writes")
    }
}

/// Opt-in acceptance on a real profile. The selected record is supplied by the
/// local test runner, never embedded in this public test file. CI skips this
/// class without NUKE_UI_REAL_VEHICLE_ID; these tests perform navigation only.
final class VehicleProfileNativeInteractionUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func openRealProfile(at section: String? = nil, identityMark: Bool = false) throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard let vehicleID = env["NUKE_UI_REAL_VEHICLE_ID"], UUID(uuidString: vehicleID) != nil else {
            throw XCTSkip("Supply NUKE_UI_REAL_VEHICLE_ID through the local test-runner environment to verify a real profile")
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["NUKE_DEBUG_VEHICLE_ID": vehicleID, "NUKE_DEBUG_PRESENT_VEHICLE": "1"]
        if let section { app.launchEnvironment["NUKE_DEBUG_SCROLL_TO"] = section }
        if identityMark { app.launchEnvironment["NUKE_DEBUG_IDENTITY_MARK"] = "1" }
        // Optional existing account context; never log or persist these tokens.
        for key in ["NUKE_DEBUG_ACCESS_TOKEN", "NUKE_DEBUG_REFRESH_TOKEN"] {
            if let value = env[key] { app.launchEnvironment[key] = value }
        }
        app.launch()
        let ready = app.buttons[identityMark ? "identity-mark-artwork" : "vehicle.done"]
        XCTAssertTrue(ready.waitForExistence(timeout: 45), "The actual profile must load its requested surface before navigation is tested")
        return app
    }

    func testRealConfigurationTokenOpensCitedPhotoAndReturns() throws {
        guard let dimension = ProcessInfo.processInfo.environment["NUKE_UI_WITNESSED_TOKEN"],
              !dimension.isEmpty else { throw XCTSkip("Supply the dimension with a cited photo on the selected profile") }
        let app = try openRealProfile()
        let titleToken = app.buttons["vehicle.title.token." + dimension].firstMatch
        let token = titleToken.exists ? titleToken : app.buttons["header-token-" + dimension].firstMatch
        for _ in 0..<20 where !token.isHittable { app.swipeUp() }
        XCTAssertTrue(token.isHittable)
        token.tap()
        let sheet = app.scrollViews["token-items-" + dimension].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        let witness = sheet.buttons["token-witness-photo"].firstMatch
        XCTAssertTrue(witness.waitForExistence(timeout: 10))
        // XCTest cannot compute activation points for images clipped to a sliver at
        // the bottom of a sheet. Scroll its content until the actual control is visible.
        for _ in 0..<18 {
            let visible = sheet.frame.intersection(app.frame).insetBy(dx: 0, dy: 50)
            if visible.contains(CGPoint(x: witness.frame.midX, y: witness.frame.midY)) { break }
            sheet.swipeUp()
        }
        let center = CGPoint(x: witness.frame.midX, y: witness.frame.midY)
        XCTAssertTrue(sheet.frame.intersection(app.frame).insetBy(dx: 0, dy: 50).contains(center))
        XCTAssertTrue(witness.isHittable)
        attach(app, "token-cited-witness")
        witness.tap()
        XCTAssertTrue(app.images["gallery.loaded-image"].firstMatch.waitForExistence(timeout: 30))
        attach(app, "token-cited-photo-open")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(witness.waitForExistence(timeout: 10))
    }

    @discardableResult private func wait(_ seconds: TimeInterval = 8, until condition: @escaping () -> Bool) -> Bool {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter.wait(for: [expected], timeout: seconds) == .completed
    }

    private func visiblePhoto(in app: XCUIApplication) throws -> XCUIElement {
        let photos = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vehicle.photo."))
        XCTAssertTrue(wait(35) { photos.count > 0 })
        let viewport = app.frame
        return try XCTUnwrap(photos.allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minY > viewport.minY + 120 && $0.frame.maxY < viewport.maxY - 80
        }, "A full photo must be visible to measure navigation without confusing it with an offscreen element")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testSmallSlowReverseRestoresNativeControlsAndDoneDismisses() throws {
        let app = try openRealProfile(at: "photos")
        let density = app.buttons["vehicle.gallery-density"]
        XCTAssertTrue(wait(45) { density.exists && density.isHittable })
        let window = app.windows.firstMatch
        let initialNavigationFrame = app.navigationBars.firstMatch.frame
        // Use a standard scroll for setup. A press/drag beginning on a photo can
        // become a photo tap in UI automation; a missing Done is not by itself
        // evidence that the profile's navigation minimized.
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertFalse(app.buttons["Close"].firstMatch.exists, "Browsing must remain in the profile, not enter the full-screen viewer")
        let anchor = try visiblePhoto(in: app)
        let done = app.buttons["vehicle.done"]
        XCTAssertTrue(wait { !done.exists || !done.isHittable }, "Browsing forward should yield the navigation space")
        attach(app, "profile-navigation-minimized")

        let anchorID = anchor.identifier
        let beforeY = anchor.frame.minY
        // The date-caption baseline is part of the scrolling record, outside the
        // photo button. This isolates a slow pan from the viewer's tap gesture.
        let reverseStart = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: anchor.frame.midX, dy: anchor.frame.maxY + 8))
        let reverseEnd = reverseStart.withOffset(CGVector(dx: 0, dy: 24))
        reverseStart.press(forDuration: 0.05, thenDragTo: reverseEnd,
                           withVelocity: XCUIGestureVelocity(rawValue: 24), thenHoldForDuration: 0.1)
        attach(app, "profile-navigation-after-slow-reverse")
        XCTAssertFalse(app.buttons["Close"].firstMatch.exists, "The slow reverse must scroll the profile without opening a photo")
        XCTAssertTrue(wait { done.exists && done.isHittable }, "A small, slow reverse gesture must restore Done without returning to the top")
        let samePhoto = app.buttons[anchorID]
        XCTAssertTrue(samePhoto.isHittable, "Restoring navigation must retain the current evidence in view")
        XCTAssertLessThan(abs(samePhoto.frame.minY - beforeY), 60, "The bar must not add a layout jump to a 24pt reverse gesture")
        attach(app, "profile-navigation-restored")

        // A quiet header tap is the second restoration route, with no scrolling
        // or return to the top. Check the real native bar on iOS 27 and the
        // dedicated fallback target on older supported systems.
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertFalse(app.buttons["Close"].firstMatch.exists)
        let tapAnchor = try visiblePhoto(in: app)
        let tapAnchorID = tapAnchor.identifier
        let beforeTapY = tapAnchor.frame.minY
        XCTAssertTrue(wait { !done.exists || !done.isHittable })
        let reveal = app.buttons["vehicle.reveal-controls"]
        if reveal.exists, reveal.isHittable {
            reveal.tap()
        } else {
            let bar = app.navigationBars.firstMatch
            let frame = bar.exists && bar.frame.height > 0 ? bar.frame : initialNavigationFrame
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
        XCTAssertFalse(app.buttons["Close"].firstMatch.exists, "Restoring the header must not activate the evidence below it")
        XCTAssertTrue(wait { done.exists && done.isHittable }, "Tapping the quiet minimized header must restore its controls")
        let photoAfterTap = app.buttons[tapAnchorID]
        XCTAssertTrue(photoAfterTap.isHittable)
        XCTAssertLessThan(abs(photoAfterTap.frame.minY - beforeTapY), 16, "A header tap must preserve the photo's position")
        attach(app, "profile-navigation-tap-restored")

        let menu = app.buttons["vehicle.actions-menu"]
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        XCTAssertTrue(app.buttons["vehicle.share"].waitForExistence(timeout: 5), "The restored native actions control must respond")
        // The icon is there only for a car with work or an appraisal this viewer can read.
        if let work = app.buttons.matching(identifier: "vehicle.work-labor").allElementsBoundByIndex.first(where: \.isHittable) {
            work.tap()
            let workBar = app.navigationBars["Work & labor"]
            XCTAssertTrue(workBar.waitForExistence(timeout: 20))
            workBar.buttons.firstMatch.tap()
        } else {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()   // closes the menu
        }
        XCTAssertTrue(wait { done.exists && done.isHittable })
        done.tap()
        XCTAssertTrue(wait { app.buttons["debug.open-vehicle"].isHittable && !done.exists }, "Done must dismiss an actual presented profile")
    }

    func testPinchReflowsRealPhotosAndPreservesTapToOpen() throws {
        let app = try openRealProfile(at: "photos")
        XCTAssertTrue(wait(45) { app.buttons["vehicle.gallery-density"].isHittable })
        let original = try visiblePhoto(in: app)
        let photoID = original.identifier
        let initialWidth = original.frame.width
        original.pinch(withScale: 0.55, velocity: -0.35)
        let samePhoto = app.buttons[photoID]
        XCTAssertTrue(wait { samePhoto.isHittable && samePhoto.frame.width < initialWidth - 10 }, "Pinching inward should show smaller, denser photos without losing the selected photo")
        let denseWidth = samePhoto.frame.width
        attach(app, "profile-gallery-dense")
        samePhoto.pinch(withScale: 1.8, velocity: 0.35)
        XCTAssertTrue(wait { samePhoto.isHittable && samePhoto.frame.width > denseWidth + 10 }, "Spreading should enlarge the same evidence")
        attach(app, "profile-gallery-enlarged")
        samePhoto.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), "The grid's magnification gesture must not steal the photo's tap")
        close.tap()
        XCTAssertTrue(wait { app.buttons[photoID].isHittable }, "Closing the photo returns to the same contact-sheet location")
    }

    func testProfileActionsKeepDistinctAccessibilityTargets() throws {
        let app = try openRealProfile()
        let share = app.buttons["vehicle.share"]
        XCTAssertTrue(wait(35) { share.exists && share.isHittable })
        XCTAssertLessThanOrEqual(app.buttons.matching(identifier: "vehicle.work-labor").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "vehicle.share").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "vehicle.save").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "vehicle.actions").count, 0, "A container identifier must not replace every action's identity")
        XCTAssertGreaterThanOrEqual(share.frame.height, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["vehicle.save"].frame.height, 44)
        attach(app, "profile-distinct-native-actions")
        app.buttons["vehicle.done"].tap()
        XCTAssertTrue(wait { app.buttons["debug.open-vehicle"].isHittable })
    }

    func testIdentityArtworkAndCitedLinksRemainReachable() throws {
        let app = try openRealProfile()
        let mark = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vehicle-identity-mark-")).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 30), "The actual vehicle profile must expose its identity card")
        for _ in 0..<8 {
            if mark.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(mark.isHittable, "A real identity card must be reachable by scrolling the vehicle profile")
        attach(app, "identity-profile-entry")
        mark.tap()
        let artwork = app.buttons["identity-mark-artwork"]
        XCTAssertTrue(wait { artwork.isHittable })
        let markTitle = app.staticTexts["identity-mark-title"].label
        XCTAssertFalse(markTitle.isEmpty)
        attach(app, "identity-real-reference-artwork")
        artwork.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), "Reference artwork must open the full-screen evidence viewer")
        XCTAssertFalse(app.navigationBars["Identity"].isHittable)
        XCTAssertTrue(app.images["gallery.loaded-image"].firstMatch.waitForExistence(timeout: 30), "The full-screen viewer must receive and load the reference image, not present an empty gallery")
        attach(app, "identity-artwork-fullscreen")
        close.tap()
        XCTAssertTrue(app.navigationBars["Identity"].waitForExistence(timeout: 10))

        let factoryPage = app.buttons["identity-mark-factory-page"]
        for _ in 0..<12 {
            if factoryPage.exists, factoryPage.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(factoryPage.exists && factoryPage.isHittable, "The cited factory page must be available directly in the identity record")
        factoryPage.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertTrue(app.images["gallery.loaded-image"].firstMatch.waitForExistence(timeout: 30), "The factory reference must open its actual document page")
        attach(app, "identity-factory-page-fullscreen")
        close.tap()
        XCTAssertTrue(app.navigationBars["Identity"].waitForExistence(timeout: 10))

        func openCitation(_ identifier: String, captureName: String, replacement: Bool = false) {
            let link = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            for _ in 0..<12 {
                if link.exists, link.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(link.exists && link.isHittable, "The cited reference or supplier must be reachable from this identity sheet")
            attach(app, captureName + "-link")
            link.tap()
            let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
            XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20), "The source link must hand off to the browser")
            XCTAssertTrue(safari.webViews.firstMatch.waitForExistence(timeout: 30), "The cited document or supplier page must replace Safari's start page")
            if replacement {
                let product = safari.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", markTitle)).firstMatch
                XCTAssertTrue(product.waitForExistence(timeout: 30), "The supplier must render the selected mark's product, not a previous page")
            }
            attach(safari, captureName + "-browser")
            app.activate()
            XCTAssertTrue(app.navigationBars["Identity"].waitForExistence(timeout: 10), "Returning from a source must preserve the identity sheet")
        }

        // These are read-only source/product links. No cart, ordering or payment
        // action is exercised, and no private vehicle identifier is embedded.
        // The native image above verifies the cited page itself. Opening the
        // original PDF here verifies its browser handoff, not PDF rendering.
        openCitation("identity-mark-reference", captureName: "identity-original-document-handoff")
        openCitation("identity-mark-replacement", captureName: "identity-replacement-source", replacement: true)
        app.navigationBars["Identity"].buttons["Done"].tap()
        XCTAssertTrue(wait { mark.exists && mark.isHittable }, "Closing the identity sheet must return to the same vehicle mark")
        let done = app.buttons["vehicle.done"]
        if !done.isHittable {
            let reveal = app.buttons["vehicle.reveal-controls"]
            XCTAssertTrue(wait { reveal.isHittable }, "A scrolled profile must retain its control-reveal target")
            reveal.tap()
        }
        XCTAssertTrue(wait { done.exists && done.isHittable })
    }
}
