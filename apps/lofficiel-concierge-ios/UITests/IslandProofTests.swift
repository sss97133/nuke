// IslandProofTests.swift — a villa's page and its request, on live rows, with a screenshot of each step.
// PROOF_DIR also writes them to a folder (TEST_RUNNER_PROOF_DIR is forwarded into the runner as PROOF_DIR).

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

    /// A villa page opened directly (debug hook), timed to its night strip and rates. This one has both.
    func test03b_VillaDossier() {
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = "sbh-lurin-nirvana"
        let t0 = Date(); app.launch()
        let nights = app.descendants(matching: .any).matching(identifier: "dossier.nights").firstMatch
        XCTAssertTrue(nights.waitForExistence(timeout: 30), "villa night strip never appeared")
        record("villa_dossier_nights_from_launch", Date().timeIntervalSince(t0))
        sleep(2); shot("09a-villa-dossier")
        app.swipeUp(); sleep(1); shot("09b-villa-dossier-large")
        app.swipeUp(); sleep(1)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "dossier.rates").firstMatch.exists)
        shot("09c-villa-rates")
        app.swipeUp(); sleep(1); shot("09d-villa-bottom")
    }

    /// The disconnected path must work without calling the submission RPC.
    func test06_SaveVillaWhileClosed() throws {
        app.launchEnvironment["LOFFICIEL_GUIDE_TEST"] = "1"
        app.launchEnvironment["LOFFICIEL_TEST_DESK"] = "offline"
        app.launchEnvironment["LOFFICIEL_DEBUG_UNIT"] = "sbh-lurin-nirvana"
        app.launch()
        func reveal(_ id: String) -> XCUIElement {
            let item = app.buttons[id].firstMatch, page = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 90)
            for _ in 0..<9 {
                if item.waitForExistence(timeout: 1), page.contains(CGPoint(x: item.frame.midX, y: item.frame.midY)) { break }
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
