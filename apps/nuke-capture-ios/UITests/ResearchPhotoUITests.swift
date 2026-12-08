import XCTest

final class ResearchPhotoUITests: XCTestCase {
    private let imageID = "07501462-e72f-4473-b2e4-4d6694308dbd"

    override func setUp() {
        continueAfterFailure = false
    }

    private func openTopic(_ mode: String = "available") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "client"]
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "profile", "NUKE_FIXTURE_SCENARIO": "research-photo",
                                 "NUKE_FIXTURE_RESEARCH_PHOTO_STATE": mode, "NUKE_FIXTURE_SWITCH_ACCOUNT": "1"]
        app.launch()
        let entry = app.buttons["profile.research"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        for _ in 0..<5 where !entry.isHittable { app.swipeUp() }
        entry.tap()
        let topic = app.buttons["research.topic.Ford.Bronco"]
        XCTAssertTrue(topic.waitForExistence(timeout: 12))
        XCTAssertTrue(topic.label.contains("3 events"))
        topic.tap()
        return app
    }

    private func openImage(_ app: XCUIApplication) {
        let photo = app.buttons["research.photo." + imageID]
        for _ in 0..<4 where !photo.isHittable { app.swipeUp() }
        XCTAssertTrue(photo.isHittable)
        XCTAssertTrue(photo.label.contains("2 opens"))
        photo.tap()
    }

    func testExactOpenedImageAndAccountChange() {
        let external = ProcessInfo.processInfo.environment["NUKE_TEST_PUBLIC_RESEARCH_IMAGE"] == "1"
        let app = openTopic(external ? "public-image" : "available")
        let photo = app.buttons["research.photo." + imageID]
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Photo browsing events"].exists)
        XCTAssertTrue(app.staticTexts["Photo opens"].exists)
        openImage(app)
        let opened = app.images["gallery.loaded-image"].firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 12))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Exact opened research photo"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["fixture.switch-account"].tap()
        XCTAssertTrue(app.staticTexts["Sign in to see your research photo"].waitForExistence(timeout: 10))
        XCTAssertFalse(opened.exists)
    }

    func testCurrentReceiptRequiredEvenWhileGalleryRowExists() {
        let app = openTopic("receipt-withdrawn")
        openImage(app)
        XCTAssertTrue(app.staticTexts["Photograph unavailable"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.images["gallery.loaded-image"].exists)
    }

    func testWithdrawnGalleryImageShowsUnavailable() {
        let app = openTopic("gallery-withdrawn")
        openImage(app)
        XCTAssertTrue(app.staticTexts["Photograph unavailable"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.images["gallery.loaded-image"].exists)
    }
}
