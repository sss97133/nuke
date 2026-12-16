// IslandProofTests.swift — walks every tap path on live rows, screenshots each
// screen to PROOF_DIR, and measures the hub's first load and a dossier open,
// cold and warm. Run:
//   PROOF_DIR=~/nuke-logs/.../ios-proof/<build> xcodebuild test -scheme LOfficiel-iOS …
// (TEST_RUNNER_PROOF_DIR is forwarded into the runner as PROOF_DIR.)

import XCTest

final class IslandProofTests: XCTestCase {
    var app: XCUIApplication!
    var proofDir: URL? {
        ProcessInfo.processInfo.environment["PROOF_DIR"].map { URL(fileURLWithPath: $0) }
    }
    var timings: [String: Double] = [:]

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["LOFFICIEL_UITEST"] = "1"
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "operations"
        app.launchArguments += ["-mapImagery", "NO"]   // the default map, not a toggle left on by an earlier run
    }

    func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = proofDir {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }

    func record(_ name: String, _ seconds: Double) {
        timings[name] = seconds
        if let dir = proofDir {
            let line = "\(name)\t\(Int(seconds * 1000))ms\n"
            let url = dir.appendingPathComponent("timings.tsv")
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
            else { try? line.write(to: url, atomically: true, encoding: .utf8) }
        }
    }

    /// First pin or cluster on the map.
    func firstMark() -> XCUIElement {
        let pin = app.descendants(matching: .any).matching(identifier: "pin.villa").firstMatch
        if pin.exists { return pin }
        return app.descendants(matching: .any).matching(identifier: "cluster").firstMatch
    }

    func waitForMap(_ timeout: TimeInterval = 30) -> Double? {
        let t0 = Date()
        while Date().timeIntervalSince(t0) < timeout {
            if app.descendants(matching: .any).matching(identifier: "pin.villa").firstMatch.exists
                || app.descendants(matching: .any).matching(identifier: "cluster").firstMatch.exists {
                return Date().timeIntervalSince(t0)
            }
            usleep(50_000)
        }
        return nil
    }

    func close() {
        let x = app.buttons["Close"].firstMatch
        if x.waitForExistence(timeout: 3) { x.tap() } else { app.swipeDown() }
        sleep(1)
    }

    func test01_HubColdAndWarm() {
        // Cold: wipe caches by launching with a reset flag.
        app.launchEnvironment["LOFFICIEL_RESET_CACHE"] = "1"
        let t0 = Date(); app.launch()
        let mapReady = waitForMap()
        XCTAssertNotNil(mapReady, "no pin or cluster appeared")
        record("hub_first_pins_cold", Date().timeIntervalSince(t0))
        sleep(3)
        shot("01-hub-cold")
        app.terminate()
        // Warm: cache on disk.
        app.launchEnvironment["LOFFICIEL_RESET_CACHE"] = "0"
        let t1 = Date(); app.launch()
        _ = waitForMap()
        record("hub_first_pins_warm", Date().timeIntervalSince(t1))
        sleep(2)
        shot("02-hub-warm")
    }

    func test02_HeaderDefinitions() {
        app.launch(); _ = waitForMap()
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'datum.header.'"))
        if tiles.count == 0 { shot("03-header-absent"); return }
        for i in 0..<min(tiles.count, 5) {
            let t = tiles.element(boundBy: i)
            let id = t.identifier
            t.tap(); sleep(1)
            shot("03-header-\(id.replacingOccurrences(of: "datum.header.", with: ""))")
            close()
        }
    }

    func test03_FilterAndPinDossier() {
        app.launch(); _ = waitForMap()
        let villas = app.buttons["filter.villa"]
        if villas.waitForExistence(timeout: 5) { villas.tap(); sleep(2); shot("04-filter-villas"); villas.tap() }
        // Zoom into a cluster until a pin is tappable.
        for _ in 0..<4 {
            let pin = app.descendants(matching: .any).matching(identifier: "pin.villa").firstMatch
            if pin.exists && pin.isHittable { break }
            let c = app.descendants(matching: .any).matching(identifier: "cluster").firstMatch
            if c.exists && c.isHittable { c.tap(); sleep(2) } else { break }
        }
        shot("05-zoomed")
        // A pin in the open map, between the filter row and the drawer (not one under the header).
        let pins = app.descendants(matching: .any).matching(identifier: "pin.villa").allElementsBoundByIndex
        guard let pin = pins.first(where: { $0.frame.minY > 360 && $0.frame.maxY < 680 && $0.frame.minX > 10 && $0.frame.maxX < 390 })
        else { XCTFail("no villa pin in the open map"); return }
        print("PROBE tapping pin \(pin.label) at \(pin.frame)")
        let t0 = Date()
        pin.tap()
        let dossier = app.descendants(matching: .any).matching(identifier: "dossier.state").firstMatch
        XCTAssertTrue(dossier.waitForExistence(timeout: 10))
        record("dossier_open_cold", Date().timeIntervalSince(t0))
        sleep(2)
        shot("06-dossier-medium")
        app.swipeUp(); sleep(1)
        shot("07-dossier-large")
        dossier.tap(); sleep(1); shot("08-dossier-state-definition"); close()
        let rates = app.descendants(matching: .any).matching(identifier: "dossier.rates").firstMatch
        if rates.exists { rates.swipeUp(); sleep(1); shot("09-dossier-rates") }
        app.swipeUp(); sleep(1); shot("10-dossier-bottom")
        app.buttons["dossier.close"].firstMatch.tap(); sleep(1)
        // Warm dossier: same pin again.
        let t1 = Date()
        pin.tap()
        _ = app.descendants(matching: .any).matching(identifier: "dossier.state").firstMatch.waitForExistence(timeout: 10)
        record("dossier_open_warm", Date().timeIntervalSince(t1))
    }

    /// A villa page opened directly (debug hook), timed to its night strip and rates.
    func test03b_VillaDossier() {
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = "first"
        let t0 = Date(); app.launch()
        let nights = app.descendants(matching: .any).matching(identifier: "dossier.nights").firstMatch
        XCTAssertTrue(nights.waitForExistence(timeout: 30), "villa night strip never appeared")
        record("villa_dossier_nights_from_launch", Date().timeIntervalSince(t0))
        sleep(2); shot("09a-villa-dossier")
        app.swipeUp(); sleep(1); shot("09b-villa-dossier-large")
        let rates = app.descendants(matching: .any).matching(identifier: "dossier.rates").firstMatch
        if rates.exists { rates.swipeUp(); sleep(1) }
        shot("09c-villa-rates")
        app.swipeUp(); sleep(1); shot("09d-villa-bottom")
    }

    func test04_DrawerFeedAndTonight() {
        app.launch(); _ = waitForMap()
        let drawer = app.descendants(matching: .any).matching(identifier: "hub.drawer").firstMatch
        if drawer.exists { drawer.swipeUp(); sleep(1) }
        shot("11-drawer-bookings")
        let tonight = app.buttons["Tonight"].firstMatch
        if tonight.exists { tonight.tap(); sleep(1); shot("12-drawer-tonight") }
        let card = app.buttons.matching(identifier: "feed.card").firstMatch
        if app.buttons["Latest bookings"].exists { app.buttons["Latest bookings"].tap(); sleep(1) }
        if card.exists { card.tap(); sleep(2); shot("13-feed-card-opens-villa"); close() }
    }

    func test05_TrayNewsLibrary() {
        app.launch(); _ = waitForMap()
        app.buttons["hub.requests"].tap(); sleep(2); shot("14-requests-tray"); close()
        let news = app.buttons["hub.whatsnew"]
        _ = news.waitForExistence(timeout: 5)
        for _ in 0..<3 where !app.otherElements["whatsnew"].exists && !app.navigationBars["What's new"].exists {
            news.tap(); sleep(1)
        }
        shot("15-whats-new"); close()
        // The L’Officiel edition exposes the reading room from the island too.
        let library = app.buttons["hub.library"].firstMatch
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 6))
        library.tap()
        let exit = app.buttons["Close the reading room"].firstMatch
        XCTAssertTrue(exit.wait(for: \.isHittable, toEqual: true, timeout: 8))
        shot("15a-reading-room-from-the-island")
        exit.tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 5))
        XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 6))
        shot("15b-reading-room-return")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Freed'")).firstMatch.tap(); sleep(1); shot("16-feed-freed")
        shot("17-back-on-island")
    }

    /// One real request, marked TEST in its subject (the app prefixes it under LOFFICIEL_UITEST).
    func test06_RequestLadder() throws {
        guard ProcessInfo.processInfo.environment["PROOF_REQUEST"] == "1" else { throw XCTSkip("set PROOF_REQUEST=1") }
        app.launch(); _ = waitForMap()
        for _ in 0..<4 {
            let pin = app.descendants(matching: .any).matching(identifier: "pin.villa").firstMatch
            if pin.exists && pin.isHittable { break }
            let c = app.descendants(matching: .any).matching(identifier: "cluster").firstMatch
            if c.exists && c.isHittable { c.tap(); sleep(2) } else { break }
        }
        app.descendants(matching: .any).matching(identifier: "pin.villa").firstMatch.tap()
        let commit = app.buttons["request.commit"]
        XCTAssertTrue(commit.waitForExistence(timeout: 10))
        commit.tap(); sleep(1); shot("18-request-confirm")
        app.buttons["Send request to the house"].tap()
        let status = app.buttons["request.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        sleep(2); shot("19-request-status")
        status.tap(); sleep(3); shot("20-request-ladder")
    }
}
