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
        XCTAssertTrue(tiles.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let ids = tiles.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.contains("datum.header.stays_booked"))
        let definitions = ["datum.header.stays_booked": "free to unavailable",
                           "datum.header.stays_value": "cannot establish a sale",
                           "datum.header.nye_fill": "at least one blocked night"]
        for id in ids {
            let tile = app.buttons[id].firstMatch
            XCTAssertTrue(tile.wait(for: \.isHittable, toEqual: true, timeout: 5))
            tile.tap()
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
            if let phrase = definitions[id] {
                let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", phrase)).firstMatch
                XCTAssertTrue(explanation.waitForExistence(timeout: 5))
            }
            shot("03-header-\(id.replacingOccurrences(of: "datum.header.", with: ""))")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
    }

    func test03_FilterAndPinDossier() {
        app.launch(); _ = waitForMap()
        let villas = app.buttons["filter.villa"]
        XCTAssertTrue(villas.waitForExistence(timeout:5))
        villas.tap()
        sleep(2)
        shot("04-filter-villas")

        // MapKit can expose a member to accessibility while a cluster still
        // covers its tap point. Follow the visible cluster until a free villa
        // can be tapped between the controls and the list on this device.
        let screen = app.frame
        let space = CGRect(x:screen.width * 0.04, y:screen.height * 0.31,
                           width:screen.width * 0.92, height:screen.height * 0.34)
        let marks = app.descendants(matching:.any)
        let dossier = marks.matching(identifier:"dossier.state").firstMatch
        func target(_ rect:CGRect) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset:CGVector(dx:rect.midX/screen.width,dy:rect.midY/screen.height))
        }
        var opened: XCUICoordinate?
        var missed = [CGPoint]()
        func distance(_ box:CGRect) -> CGFloat {
            hypot(box.midX - space.midX,box.midY - space.midY)
        }
        for step in 0..<6 {
            // Each snapshot describes one settled camera. Asking MapKit for
            // each of hundreds of pin frames separately mixes different views.
            guard let root = try? app.snapshot() else { break }
            var queue = [root]
            var clusters = [CGRect](), pins = [CGRect]()
            while let element = queue.popLast() {
                if element.identifier == "cluster" { clusters.append(element.frame) }
                if element.identifier == "pin.villa" { pins.append(element.frame) }
                queue.append(contentsOf:element.children)
            }
            // The whole-island and district overviews can both contain
            // virtual members in the snapshot. First drill through the two
            // visible levels. Prefer a central, unoccluded pin from there.
            let cluster = clusters.filter { space.contains($0) && !$0.isEmpty }.min {
                distance($0) < distance($1)
            }
            let free = pins.filter { box in
                space.contains(box) && !box.isEmpty &&
                !clusters.contains(where:{ $0.insetBy(dx:-5,dy:-5).intersects(box) }) &&
                !missed.contains(where:{ box.insetBy(dx:-4,dy:-4).contains($0) })
            }.min { distance($0) < distance($1) }
            if let cluster, step < 2 || free == nil {
                shot("04-district-\(step)")
                target(cluster).tap()
                sleep(2)
                missed.removeAll()
            } else if let free {
                shot("05-zoomed")
                let pin = target(free)
                let t0 = Date()
                pin.tap()
                if dossier.waitForExistence(timeout:5) {
                    opened = pin
                    record("dossier_open_cold",Date().timeIntervalSince(t0))
                    break
                }
                missed.append(CGPoint(x:free.midX,y:free.midY))
            } else { break }
        }
        guard let pin = opened else {
            shot("05-no-visible-dossier")
            XCTFail("No villa in the open map reached the dossier")
            return
        }
        sleep(2)
        shot("06-dossier-medium")
        app.swipeUp(); sleep(1)
        shot("07-dossier-large")
        dossier.tap(); sleep(1); shot("08-dossier-state-definition"); close()
        let rates = app.descendants(matching: .any).matching(identifier: "dossier.rates").firstMatch
        if rates.exists {
            // The nights and the request come first, so the rates can start below the fold.
            for _ in 0..<4 where !rates.isHittable { app.swipeUp() }
            sleep(1); shot("09-dossier-rates")
        }
        app.swipeUp(); sleep(1); shot("10-dossier-bottom")
        app.buttons["dossier.close"].firstMatch.tap(); sleep(1)
        // Warm dossier: same pin again.
        let t1 = Date()
        pin.tap()
        XCTAssertTrue(dossier.waitForExistence(timeout:10))
        record("dossier_open_warm", Date().timeIntervalSince(t1))
    }

    /// A villa page opened directly (debug hook), timed to its night strip and rates. This one has both.
    func test03b_VillaDossier() {
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = "sbh-lurin-nirvana"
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
        if app.buttons["Calendar changes"].exists { app.buttons["Calendar changes"].tap(); sleep(1) }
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
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reopened'")).firstMatch.tap(); sleep(1); shot("16-feed-freed")
        shot("17-back-on-island")
    }

    /// The disconnected path must work without calling the submission RPC.
    func test06_SaveVillaWhileClosed() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "offline"
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = "sbh-lurin-nirvana"
        app.launch()
        func reveal(_ id: String) -> XCUIElement {
            let item = app.buttons[id].firstMatch
            for _ in 0..<7 {
                if item.wait(for: \.isHittable, toEqual: true, timeout: 1) { break }
                app.swipeUp()
            }
            return item
        }
        let nights = app.descendants(matching: .any)["dossier.nights"].firstMatch
        XCTAssertTrue(nights.waitForExistence(timeout: 35))
        let next = app.buttons["Later nights"].firstMatch
        // The photos and the model put the calendar below the fold on a phone.
        for _ in 0..<4 where !next.isHittable {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.81))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.40))
            from.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        guard next.isHittable else { return XCTFail("No later nights") }
        let date = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'night.'")).firstMatch
        let initial = date.identifier
        next.tap()
        XCTAssertTrue(app.buttons[initial].waitForNonExistence(timeout: 5))
        guard date.wait(for: \.isHittable, toEqual: true, timeout: 6) else { return XCTFail("No arrival choice") }
        let arrival = date.label + " " + String(date.identifier.dropFirst("night.".count).prefix(4))
        date.tap()
        let dismiss = app.buttons.matching(NSPredicate(format: "label == 'Close' AND identifier != 'dossier.close'")).firstMatch
        guard dismiss.wait(for: \.isHittable, toEqual: true, timeout: 6) else { return XCTFail("Missing night details") }
        dismiss.tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 6))
        let open = reveal("request.commit")
        XCTAssertTrue(open.isHittable)
        open.tap()
        let save = reveal("request.send")
        guard save.isHittable && save.label == "Save on this phone" else {
            return XCTFail("No local save offered, stopped before any submission")
        }
        XCTAssertTrue(app.descendants(matching: .any)["request.guests"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["request.nights"].firstMatch.exists)
        shot("Villa request while desk closed")
        save.tap()
        let result = app.staticTexts["request.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Not sent yet")
        let when = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", arrival)).firstMatch
        XCTAssertTrue(when.waitForExistence(timeout: 6), "The chosen night must carry into the saved request")
        shot("Saved on this phone")
        app.terminate()
        // The house and its status service are both unreachable on relaunch.
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "disconnected"
        app.launch()
        XCTAssertTrue(nights.waitForExistence(timeout: 35))
        let entry = reveal("request.status")
        XCTAssertTrue(entry.label.localizedCaseInsensitiveContains("Not sent yet"), entry.label)
        shot("Draft after relaunch")
        let remove = reveal("request.remove")
        guard remove.isHittable else { return XCTFail("Cannot remove the draft") }
        remove.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        XCTAssertFalse(entry.exists)
        shot("Offline draft removed")
    }

    /// One real request, sent the way a guest sends it and marked TEST in its subject (the app prefixes it under
    /// LOFFICIEL_UITEST). It reaches the house's inbox and nobody else.
    func test06_RequestLadder() throws {
        guard ProcessInfo.processInfo.environment["PROOF_REQUEST"] == "1" else { throw XCTSkip("set PROOF_REQUEST=1") }
        continueAfterFailure = false
        app.launchEnvironment["LOFFICIEL_DEBUG_SCREEN"] = "search"
        app.launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap(); field.typeText("Bagatelle")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.' AND label CONTAINS[c] 'Bagatelle'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let ask = app.buttons["request.commit"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["request.house"].waitForExistence(timeout: 6), "The house must be taking requests")
        ask.tap()
        let send = app.buttons["request.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8))
        for _ in 0..<4 where !send.isHittable { app.swipeUp() }
        XCTAssertEqual(send.label, "Send to the house")
        shot("18-request-form")
        send.tap()
        let result = app.staticTexts["request.result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        XCTAssertEqual(result.label, "Received")
        shot("19-request-received")
        app.buttons["request.close"].firstMatch.tap()
        let status = app.buttons["request.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        shot("20-request-on-the-page")
        status.tap(); sleep(3); shot("21-requests")
    }
}
