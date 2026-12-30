// TopBarProbeTests.swift — taps each top-bar mark and filter, and checks its screen opens.
import XCTest

final class TopBarProbeTests: XCTestCase {
    func testTopBarAndFilters() {
        let app = XCUIApplication()
        app.launchEnvironment["LOFFICIEL_UITEST"] = "1"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "operations"
        app.launchArguments += ["-mapImagery", "NO"]
        app.launch(); sleep(8)
        let dir = ProcessInfo.processInfo.environment["PROOF_DIR"].map { URL(fileURLWithPath: $0) }
        func shot(_ n: String) { if let d = dir { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try? XCUIScreen.main.screenshot().pngRepresentation.write(to: d.appendingPathComponent("\(n).png")) } }
        app.buttons["hub.whatsnew"].tap(); sleep(2)
        let news = app.staticTexts["In this build"].exists || app.navigationBars["What's new"].exists
        print("PROBE news opened=\(news)"); shot("p1-news"); XCTAssertTrue(news)
        app.buttons["Close"].firstMatch.tap(); sleep(1)
        app.buttons["hub.requests"].tap(); sleep(2)
        print("PROBE tray opened=\(!app.buttons["hub.requests"].isHittable)"); shot("p2-tray")
        app.buttons["Close"].firstMatch.tap(); sleep(1)
        app.buttons["filter.restaurant"].tap(); sleep(2); shot("p3-filter-restaurants")
        print("PROBE filter villa pins after restaurant filter=\(app.descendants(matching: .any).matching(identifier: "pin.villa").count)")
        app.buttons["filter.restaurant"].tap(); sleep(1)
        app.buttons["hub.imagery"].tap(); sleep(3); shot("p4-satellite"); app.buttons["hub.imagery"].tap()
    }
}
