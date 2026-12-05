import XCTest

final class VehicleSaleReadUITests: XCTestCase {
    func testRecordedSaleCanRetryItsComparison() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor", "-ignitionComplete", "YES"]
        app.launchEnvironment["NUKE_FIXTURE_SCENARIO"] = "garage-cards"
        app.launchEnvironment["NUKE_FIXTURE_RETRY_SALE"] = "1"
        app.launchEnvironment["NUKE_DEBUG_VEHICLE_ID"] = "00000000-0000-4000-8000-00000000c101"
        app.launchEnvironment["NUKE_DEBUG_LISTING"] = "1"
        app.launch()

        let retry = app.buttons["vehicle.sale.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["vehicle.sale.block"].exists)
        retry.tap()
        let sale = app.buttons["vehicle.sale.block"]
        XCTAssertTrue(sale.waitForExistence(timeout: 15))
        XCTAssertFalse(retry.exists)
        sale.tap()
        XCTAssertTrue(app.navigationBars["Like sales"].waitForExistence(timeout: 5))
    }
}
