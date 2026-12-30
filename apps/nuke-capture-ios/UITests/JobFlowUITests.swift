// JobFlowUITests.swift — the techs-to-jobs flows driven through the real SwiftUI screens.
//
// Every launch passes -NukeFixtureBackend 1: the app's Supabase client then talks only to the in-process
// fixture backend (Sources/NukeCapture/Debug/FixtureBackend.swift, DEBUG-only) on a fake host, so nothing
// reaches production. Each test picks a persona and a scenario, enters through a DEBUG host, taps through
// the screens and asserts the exact writer calls the backend recorded (the `fixture.writes` element).

import XCTest

final class JobFlowUITests: XCTestCase {
    // Ids and hashes the fixture readers offer (Sources/NukeCapture/Debug/Fixtures).
    let jobId = "00000000-0000-4000-8000-000000000001"
    let vehicleId = "00000000-0000-4000-8000-0000000000a1"
    let quoteId = "00000000-0000-4000-8000-0000000000f2"
    let quoteHash = String(repeating: "ab", count: 32)
    let startTermsHash = String(repeating: "7b", count: 32)
    let scopeHash = String(repeating: "12", count: 32)
    let toolRequirementId = "00000000-0000-4000-8000-0000000000d2"
    let cosignedOfferId = "00000000-0000-4000-8000-0000000000e9"
    let cosignedTermsHash = String(repeating: "9f", count: 32)
    let rawOfferHash = String(repeating: "cd", count: 32)
    let contactProfileId = "00000000-0000-4000-8000-0000000000c1"
    let pendingRequestId = "00000000-0000-4000-8000-00000000c001"
    let acceptedRequestId = "00000000-0000-4000-8000-00000000c002"

    override func setUp() {
        continueAfterFailure = false
    }

    func testFinishedFirstPageDoesNotHideActiveJobAfterPageFailureAndRetry() {
        let app = launch("client", scenario: "work-pagination", ["NUKE_DEBUG_SCREEN": "work"])
        XCTAssertTrue(app.buttons["inbox.jobs"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["inbox.jobs"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Jobs"].waitForExistence(timeout: 10))
        let empty = app.staticTexts["work.jobs.empty"]
        revealWork(empty, in: app)
        XCTAssertTrue(empty.label.contains("loaded records"), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(app.staticTexts["No jobs in progress"].exists)
        let more = app.buttons["work.jobs.more"]
        revealWork(more, in: app).tap()
        let failure = app.descendants(matching: .any).matching(identifier: "work.jobs.page-error").firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertTrue(empty.exists)
        XCTAssertFalse(app.staticTexts["No jobs in progress"].exists)
        revealWork(more, in: app)
        let retryReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: more)
        XCTAssertEqual(XCTWaiter.wait(for: [retryReady], timeout: 10), .completed, app.debugDescription)
        more.tap()
        // Wait for the successful last page before scrolling away from this section.
        let pageFinished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: more)
        XCTAssertEqual(XCTWaiter.wait(for: [pageFinished], timeout: 15), .completed, app.debugDescription)
        let active = text(app, contains: "Front brake service")
        revealWork(active, in: app).tap()
        XCTAssertTrue(app.navigationBars["Front brake service"].waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertTrue(text(app, contains: "1977 Chevrolet Blazer").waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        let back = app.navigationBars.buttons["Jobs"].firstMatch
        XCTAssertTrue(back.exists); back.tap()
        XCTAssertTrue(text(app, contains: "Front brake service · refreshed").waitForExistence(timeout: 10),
                      app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(empty.exists)
        XCTAssertFalse(more.exists)
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    func testSupportedSignatureWithoutJobDoesNotPromiseUpgradeOrSigningScreen() {
        let app = launch("client", scenario: "signature-missing-job", ["NUKE_DEBUG_SCREEN": "work"])
        let section = app.buttons["inbox.review"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10))
        section.tap()
        let item = text(app, contains: "Fixture quote without job")
        reveal(item, in: app).tap()
        XCTAssertTrue(app.staticTexts["signature.missing-job"].waitForExistence(timeout: 10), app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        XCTAssertFalse(app.staticTexts["This needs a newer version of the app to open."].exists)
        XCTAssertFalse(app.staticTexts["You sign on the next screen, where the full terms are."].exists)
        XCTAssertFalse(app.buttons["Open the job to sign"].exists)
        XCTAssertTrue(app.staticTexts["Close this item and pull down in Review to check for an updated record."].exists)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["fixture.writes"].label, "no writes")
    }

    /// Short drags keep the Work target in view instead of flicking past a
    /// lazily rendered section. Report the actual journey step on failure.
    @discardableResult
    private func revealWork(_ element: XCUIElement, in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10), file: file, line: line)
        // A row with a sliver on screen is hittable, but a tap lands on its middle: that has to be on screen too.
        let bottom = app.windows.firstMatch.frame.maxY - 40
        for upward in [true, false] {
            for _ in 0..<22 {
                if element.exists && element.isHittable && element.frame.midY < bottom { return element }
                let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
                let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                (upward ? lower : upper).press(forDuration: 0.05,
                    thenDragTo: upward ? upper : lower)
            }
        }
        diagnose(app)
        XCTFail("Work journey target not reachable: \(element)", file: file, line: line)
        return element
    }

    // MARK: Helpers

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func diagnose(_ app: XCUIApplication) {
        // The CI log filter retains error lines. Keep the failing UI tree visible there.
        for line in app.debugDescription.split(separator: "\n") { print("error: UI diagnostic: \(line)") }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func launch(_ persona: String, scenario: String, _ env: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-NukeFixtureBackend", "1", "-NukeFixturePersona", persona]
        app.launchEnvironment = env.merging(["NUKE_FIXTURE_SCENARIO": scenario]) { $1 }
        app.launch()
        waitForForeground(app)
        return app
    }

    /// The writer calls the fixture backend recorded, in order.
    private func writes(_ app: XCUIApplication) -> [[String: Any]] {
        let el = app.descendants(matching: .any)["fixture.writes"]
        XCTAssertTrue(el.waitForExistence(timeout: 5), "fixture write log missing")
        return el.label.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    private func call(_ app: XCUIApplication, _ rpc: String) -> [String: Any]? {
        writes(app).last { $0["rpc"] as? String == rpc }?["args"] as? [String: Any]
    }

    private func waitForWrite(_ app: XCUIApplication, _ rpc: String, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while call(app, rpc) == nil && Date() < deadline { usleep(300_000) }
        XCTAssertNotNil(call(app, rpc), "\(rpc) was never called")
    }

    /// Scrolls until the element is on screen (lists render lazily).
    @discardableResult
    private func reveal(_ el: XCUIElement, in app: XCUIApplication, up: Bool = true, tries: Int = 14, formIdentifier: String? = nil) -> XCUIElement {
        let keyboardAware = formIdentifier != nil
        func reachable() -> Bool {
            guard el.exists && el.isHittable else { return false }
            let keyboard = app.keyboards.firstMatch
            return !keyboardAware || !keyboard.exists || el.frame.maxY < keyboard.frame.minY
        }
        func swipe(_ upward: Bool) {
            // App-wide swipes start in the keyboard on a short visible form.
            // Drag the form's inset gutter above the keyboard instead.
            let keyboard = app.keyboards.firstMatch
            if let formIdentifier, keyboard.exists {
                // The collection container is not itself hittable on newer iOS,
                // even with visible, editable children. Identify the intended form.
                let form = app.descendants(matching: .any)[formIdentifier].firstMatch
                guard form.waitForExistence(timeout: 5) else {
                    diagnose(app)
                    XCTFail("foreground form missing: \(formIdentifier)"); return
                }
                let frame = form.frame
                let navigation = app.navigationBars.firstMatch
                let visibleTop = max(frame.minY, navigation.exists ? navigation.frame.maxY : frame.minY)
                let visibleBottom = min(frame.maxY, keyboard.frame.minY)
                guard visibleBottom > visibleTop else {
                    diagnose(app)
                    XCTFail("no visible form area above keyboard"); return
                }
                let height = visibleBottom - visibleTop
                let gutterX = frame.minX + frame.width * 0.05
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let top = origin.withOffset(CGVector(dx: gutterX, dy: visibleTop + height * 0.1))
                let bottom = origin.withOffset(CGVector(dx: gutterX, dy: visibleTop + height * 0.8))
                (upward ? bottom : top).press(forDuration: 0.05, thenDragTo: upward ? top : bottom)
            } else if upward { app.swipeUp() } else { app.swipeDown() }
        }
        var n = 0
        while !reachable() && n < tries {
            swipe(up)
            n += 1
        }
        // Past it (a slow runner can overshoot)? Search back the other way once.
        n = 0
        while !reachable() && n < tries {
            swipe(!up)
            n += 1
        }
        if !(keyboardAware ? reachable() : el.exists) {
            diagnose(app)
        }
        XCTAssertTrue(keyboardAware ? reachable() : el.exists, "not reachable: \(el)")
        return el
    }

    private func tapConfirm(_ app: XCUIApplication, _ id: String = "sign.confirm", formIdentifier: String? = nil) {
        let b = app.buttons[id].firstMatch
        reveal(b, in: app, formIdentifier: formIdentifier).tap()
    }

    private func dismissSheet(_ app: XCUIApplication) {
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8), "the Sign step didn't finish")
        done.tap()
    }

    private func text(_ app: XCUIApplication, contains s: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    /// Types into the field with this placeholder (a text field, or a multi-line text view); "" means the first text view.
    private func type(_ app: XCUIApplication, into placeholder: String, _ value: String, identifier: String? = nil) {
        let byPlaceholder = NSPredicate(format: "placeholderValue == %@", placeholder)
        let field = app.textFields.matching(byPlaceholder).firstMatch
        let view = placeholder.isEmpty ? app.textViews.firstMatch : app.textViews.matching(byPlaceholder).firstMatch
        let deadline = Date().addingTimeInterval(8)
        while identifier == nil && !field.exists && !view.exists && Date() < deadline { usleep(250_000) }
        // Multiline SwiftUI fields do not always expose placeholderValue.
        // Its stable identifier still names the actual editable control.
        let target = identifier.map { app.descendants(matching: .any)[$0].firstMatch }
            ?? (field.exists ? field : view)
        reveal(target, in: app).tap()
        // Slow runners may not have focused the field yet: wait for the keyboard, tap again if it isn't up.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) { target.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6), "the field never took focus")
        if identifier != nil { app.typeText(value) } else { target.typeText(value) }
    }

    /// Every label on the screen, scrolled top to bottom.
    private func allLabels(_ app: XCUIApplication, pages: Int = 14) -> [String] {
        var seen: [String] = []
        for _ in 0..<pages {
            seen += app.staticTexts.allElementsBoundByIndex.map(\.label)
            seen += app.buttons.allElementsBoundByIndex.map(\.label)
            app.swipeUp()
        }
        return seen
    }

    // MARK: 1. Visitor: a listed vehicle → Plan the work

    func testVisitorPlansTheWorkOnAListedVehicle() {
        let app = launch("visitor", scenario: "listing", ["NUKE_DEBUG_VEHICLE_WORK": vehicleId, "NUKE_DEBUG_LISTING": "1"])
        let plan = app.buttons["Plan the work"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
        XCTAssertTrue(app.staticTexts["Check the identity first"].waitForExistence(timeout: 10))
        reveal(app.staticTexts["Likely work"], in: app)
        reveal(text(app, contains: "No shop rate on record yet"), in: app)
        reveal(text(app, contains: "Inspection checklist"), in: app)
        let labels = allLabels(app, pages: 6)
        XCTAssertFalse(labels.contains { $0.contains("$160") }, "a placeholder labor rate reached the screen")
        XCTAssertTrue(labels.contains { $0.hasSuffix(" h") || $0.contains(" h ") }, "no hours estimate shown")
        XCTAssertTrue(writes(app).isEmpty, "a visitor reading a plan must not write")
    }

    // MARK: 2. Client: Post a job → the job → Accept quote

    func testClientPostsAJobAndAcceptsTheQuote() {
        let app = launch("client", scenario: "post-job", ["NUKE_DEBUG_VEHICLE_WORK": vehicleId])
        let post = app.buttons["Post a job"].firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 10))
        post.tap()
        type(app, into: "Describe the work in your own words", "Replace the front brake pads. Bleed the lines.", identifier: "postjob.description")
        reveal(app.buttons["postjob.post"], in: app, formIdentifier: "postjob.form").tap()
        let confirm = app.alerts["Post this job?"].buttons["Post the job"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no explicit confirm before posting")
        XCTAssertTrue(writes(app).isEmpty, "nothing may be written before the explicit confirm")
        confirm.tap()
        waitForWrite(app, "post_work_request")
        reveal(text(app, contains: "Your job is posted"), in: app, up: false)
        let posted = call(app, "post_work_request")
        XCTAssertEqual(posted?["p_vehicle_id"] as? String, vehicleId)
        XCTAssertEqual(posted?["p_description"] as? String, "Replace the front brake pads. Bleed the lines.")
        XCTAssertEqual(posted?["p_visibility"] as? String, "open")
        XCTAssertNil(posted?["p_requested_operations"], "the server splits the client's words itself")

        reveal(app.buttons["Open the job"].firstMatch, in: app).tap()
        reveal(app.staticTexts["Request · Recorded"], in: app)
        app.swipeDown(); app.swipeDown(); app.swipeDown()
        reveal(app.buttons["Accept quote"].firstMatch, in: app).tap()
        XCTAssertTrue(app.navigationBars["Accept quote"].waitForExistence(timeout: 5))
        reveal(app.staticTexts["Accepting says"], in: app)
        reveal(app.staticTexts["It does not say"], in: app)
        tapConfirm(app)
        dismissSheet(app)
        let accepted = call(app, "accept_work_order_quote")
        XCTAssertEqual(accepted?["p_quote_id"] as? String, quoteId)
        XCTAssertEqual(accepted?["p_quote_hash"] as? String, quoteHash, "accept must send the server-offered hash")
    }

    // MARK: 3. Provider: Jobs looking for someone → Make an offer; Start work; Mark the work done

    func testProviderOffersOnAnOpenRequest() {
        let app = launch("provider", scenario: "offer", ["NUKE_DEBUG_JOBS_LOOKING": "1"])
        let row = app.staticTexts["Paint touch-up on the driver door"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        // Let the page fill in its later sections first: with the Offers header scrolled out of view, the sheet
        // must still open (regression: sheets hung off section headers did nothing once the header left the screen).
        XCTAssertTrue(app.staticTexts["Stages"].waitForExistence(timeout: 10))
        sleep(2)
        reveal(app.buttons["Make an offer"].firstMatch, in: app).tap()
        XCTAssertTrue(app.navigationBars["Make an offer"].waitForExistence(timeout: 6), "the offer sheet didn't open")
        type(app, into: "Amount", "450")
        tapConfirm(app, formIdentifier: "offer.form")
        waitForWrite(app, "offer_on_requirement")
        let sent = app.staticTexts["Offer sent"].waitForExistence(timeout: 8)
        if !sent { print(app.debugDescription) }
        XCTAssertTrue(sent)
        dismissSheet(app)
        let offer = call(app, "offer_on_requirement")
        XCTAssertEqual(offer?["p_requirement_id"] as? String, toolRequirementId)
        let lines = ((offer?["p_terms"] as? [String: Any])?["lines"] as? [[String: Any]]) ?? []
        XCTAssertEqual(lines.first?["amount"] as? Double, 450)
        XCTAssertEqual(lines.first?["currency"] as? String, "USD")
    }

    func testProviderStartsWorkAndMarksItDone() {
        let app = launch("provider", scenario: "provider-start", ["NUKE_DEBUG_JOB_ID": jobId])
        let start = app.buttons["Start work"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.staticTexts["Starting says"].waitForExistence(timeout: 5))
        tapConfirm(app)
        dismissSheet(app)
        let started = call(app, "start_work")
        XCTAssertEqual(started?["p_work_order_id"] as? String, jobId)
        XCTAssertEqual(started?["p_terms_hash"] as? String, startTermsHash, "start must be pinned to the accepted terms hash")

        reveal(app.buttons["Mark the work done"].firstMatch, in: app).tap()
        tapConfirm(app)
        dismissSheet(app)
        let attested = call(app, "attest_work_completion")
        XCTAssertEqual(attested?["p_work_order_id"] as? String, jobId)
        XCTAssertEqual(attested?["p_scope_hash"] as? String, scopeHash)
        XCTAssertEqual(writes(app).map { $0["rpc"] as? String }, ["start_work", "attest_work_completion"])
    }

    // MARK: 4. Accept offer on a co-signed offer sends the terms hash (regression for #2185)

    func testAcceptingACoSignedOfferSendsTheTermsHash() {
        let app = launch("client", scenario: "cosign", ["NUKE_DEBUG_JOB_ID": jobId])
        XCTAssertTrue(app.staticTexts["Stages"].waitForExistence(timeout: 20))
        sleep(2)
        let accept = app.buttons["Accept offer"].firstMatch
        reveal(accept, in: app).tap()
        let garage = text(app, contains: "Co-signed by Fixture Garage")
        XCTAssertTrue(garage.waitForExistence(timeout: 10))
        XCTAssertTrue(garage.frame.intersects(app.frame), "Co-signer must be visible before accepting")
        tapConfirm(app)
        dismissSheet(app)
        let args = call(app, "accept_offer")
        XCTAssertEqual(args?["p_offer_id"] as? String, cosignedOfferId)
        XCTAssertEqual(args?["p_offer_hash"] as? String, cosignedTermsHash)
        XCTAssertNotEqual(args?["p_offer_hash"] as? String, rawOfferHash, "the raw offer hash ignores co-signs")
    }

    // MARK: 5. Contact via Nuke: send, accept in the inbox, write in the thread

    func testContactRequestIsSentThroughNuke() {
        let app = launch("client", scenario: "contact-send", ["NUKE_DEBUG_PROVIDER": contactProfileId])
        reveal(app.buttons["Contact via Nuke"].firstMatch, in: app).tap()
        type(app, into: "", "Could you look at my exhaust hangers?")
        // Keyboard expansion changes the sheet detent. Scroll the form's margin,
        // rather than the nested TextEditor or the provider page behind it.
        let send = app.buttons["contact.send"].firstMatch
        reveal(send, in: app, formIdentifier: "contact.form").tap()
        waitForWrite(app, "request_contact")
        XCTAssertTrue(app.staticTexts["Sent"].waitForExistence(timeout: 8))
        dismissSheet(app)
        let args = call(app, "request_contact")
        XCTAssertEqual(args?["p_context_kind"] as? String, "profile")
        XCTAssertEqual(args?["p_context_id"] as? String, contactProfileId)
        XCTAssertEqual(args?["p_recipient_user_id"] as? String, contactProfileId)
        XCTAssertEqual(args?["p_message"] as? String, "Could you look at my exhaust hangers?")
        XCTAssertFalse(args?.keys.contains { $0.contains("email") || $0.contains("phone") } ?? true)
    }

    func testInboxAcceptAndThreadMessage() {
        let app = launch("provider", scenario: "contact-inbox", ["NUKE_DEBUG_SCREEN": "work"])
        let section = app.buttons["inbox.messages"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10))
        section.tap()
        let accept = app.buttons["Accept"].firstMatch
        reveal(accept, in: app).tap()
        let accepted = call(app, "respond_contact_request")
        XCTAssertEqual(accepted?["p_id"] as? String, pendingRequestId)
        XCTAssertEqual(accepted?["p_accept"] as? Bool, true)

        reveal(text(app, contains: "Do you take K5 wiring jobs?"), in: app).tap()
        type(app, into: "Write a message", "Yes, after the 25th works.")
        let message = app.textFields["thread.draft"].firstMatch
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Yes, after the 25th works."), object: message)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 10), .completed, "Wait for the full draft before sending")
        app.buttons["thread.send"].firstMatch.tap()
        waitForWrite(app, "post_contact_message")
        let posted = call(app, "post_contact_message")
        XCTAssertEqual(posted?["p_request_id"] as? String, acceptedRequestId)
        XCTAssertEqual(posted?["p_body"] as? String, "Yes, after the 25th works.")
    }

    // MARK: 6. Privacy: a visitor never sees payment amounts or contact fields

    private let planted = ["planted.person@example.com", "702-555-0199", "Planted Person", "1 Planted Street", "4,321.09", "4321.09"]

    private func assertNothingPlanted(_ labels: [String], _ screen: String) {
        for p in planted {
            XCTAssertFalse(labels.contains { $0.contains(p) }, "\(screen) showed \(p) to a visitor")
        }
    }

    func testVisitorJobPageWithholdsPaymentsAndContact() {
        let app = launch("visitor", scenario: "privacy-job", ["NUKE_DEBUG_JOB_ID": jobId])
        XCTAssertTrue(app.staticTexts["Stages"].waitForExistence(timeout: 10))
        let labels = allLabels(app, pages: 18)
        assertNothingPlanted(labels, "job page")
        XCTAssertTrue(labels.contains { $0.contains("Shown to the people on this job") }, "payment facts must be marked withheld")
        XCTAssertTrue(writes(app).isEmpty)
    }

    func testVisitorProfileWithholdsContact() {
        let app = launch("visitor", scenario: "privacy-profile", ["NUKE_DEBUG_PROVIDER": contactProfileId])
        XCTAssertTrue(app.staticTexts["@fixture_tech"].firstMatch.waitForExistence(timeout: 10))
        assertNothingPlanted(allLabels(app, pages: 12), "profile")
    }

    func testVisitorStatementWithholdsPayments() {
        let app = launch("visitor", scenario: "privacy-job", ["NUKE_DEBUG_STATEMENT_VEHICLE": vehicleId])
        XCTAssertTrue(app.staticTexts["Totals"].firstMatch.waitForExistence(timeout: 10))
        let labels = allLabels(app, pages: 8)
        assertNothingPlanted(labels, "statement")
        XCTAssertTrue(labels.contains { $0.contains("Payments are shown to the people on this job") })
    }
}

extension JobFlowUITests {
    private func review(_ app: XCUIApplication, kind: String, ref: String) {
        let review = app.buttons["inbox.review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        review.tap()
        XCTAssertTrue(app.buttons["review.days"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        let row = app.buttons["work.review." + kind + ref].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let terms = app.buttons["review.terms"].firstMatch
        XCTAssertTrue(terms.waitForExistence(timeout: 8), app.debugDescription)
        terms.tap()
    }

    func testReviewOpensTheExactQuoteAndDoesNotSignWhileReading() {
        let app = launch("client", scenario: "inbox-terms", ["NUKE_DEBUG_SCREEN": "work"])
        review(app, kind: "quote_to_accept", ref: quoteId)
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10),app.debugDescription)
        XCTAssertTrue(text(app, contains: "Fabricate exhaust").waitForExistence(timeout: 6))
        cancel.tap()
        XCTAssertTrue(app.buttons["review.terms"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(writes(app).isEmpty)
    }

    func testReviewNeverSubstitutesNewTerms() {
        let app = launch("client", scenario: "inbox-revised", ["NUKE_DEBUG_SCREEN": "work"])
        review(app, kind: "quote_to_accept", ref: quoteId)
        XCTAssertTrue(app.staticTexts["review.changed"].firstMatch.waitForExistence(timeout: 8),app.debugDescription)
        XCTAssertFalse(app.buttons["sign.confirm"].exists)
        XCTAssertFalse(app.buttons["Accept quote"].exists)
        XCTAssertTrue(writes(app).isEmpty)
    }

    func testReviewOpensTheSelectedCoSignedOfferAndSendsOnlyItsTerms() {
        let app = launch("client", scenario: "inbox-terms", ["NUKE_DEBUG_SCREEN": "work"])
        review(app, kind: "offer_to_accept", ref: cosignedOfferId)
        XCTAssertTrue(text(app, contains: "Co-signed by Fixture Garage").waitForExistence(timeout: 10),app.debugDescription)
        tapConfirm(app)
        dismissSheet(app)
        let args = call(app, "accept_offer")
        XCTAssertEqual(args?["p_offer_id"] as? String, cosignedOfferId)
        XCTAssertEqual(args?["p_offer_hash"] as? String, cosignedTermsHash)
        XCTAssertEqual(writes(app).count, 1)
    }

    /// A guest who wrote to a house you answer for: named as a guest, answered from the same screen, once.
    func testAGuestRequestIsAnsweredFromMessages() {
        let app = launch("provider", scenario: "guest-request", ["NUKE_DEBUG_SCREEN": "work"])
        let messages = app.buttons["inbox.messages"].firstMatch
        XCTAssertTrue(messages.waitForExistence(timeout: 10))
        shot(app, "guest-1-inbox")
        messages.tap()
        XCTAssertTrue(text(app, contains: "From Guest · Fixture House").waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "guest-2-messages")
        text(app, contains: "Is the villa free").tap()
        let draft = app.descendants(matching: .any)["thread.draft"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Guest"].firstMatch.exists)
        XCTAssertFalse(text(app, contains: "Unnamed party").exists)
        shot(app, "guest-3-thread")
        draft.tap()
        draft.typeText("Yes, all seven nights.")
        app.buttons["thread.send"].firstMatch.tap()
        waitForWrite(app, "post_contact_message")
        XCTAssertTrue(app.staticTexts["Yes, all seven nights."].firstMatch.waitForExistence(timeout: 8))
        shot(app, "guest-4-answered")
        let sent = call(app, "post_contact_message")
        XCTAssertEqual(sent?["p_body"] as? String, "Yes, all seven nights.")
        XCTAssertEqual(writes(app).count, 1)
    }

    func testContactDecisionLivesBesideTheRequestInMessages() {
        let app = launch("provider", scenario: "inbox-terms", ["NUKE_DEBUG_SCREEN": "work"])
        let messages = app.buttons["inbox.messages"].firstMatch
        XCTAssertTrue(messages.waitForExistence(timeout: 10))
        messages.tap()
        let item = text(app, contains: "Could you look at the exhaust hangers")
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        item.tap()
        let accept = app.buttons["thread.accept"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 8),app.debugDescription)
        XCTAssertTrue(app.buttons["thread.decline"].exists)
        XCTAssertFalse(app.textFields["thread.draft"].exists)
        XCTAssertTrue(writes(app).isEmpty)
        accept.tap()
        waitForWrite(app, "respond_contact_request")
        XCTAssertEqual(call(app, "respond_contact_request")?["p_id"] as? String, pendingRequestId)
        XCTAssertTrue(app.descendants(matching: .any)["thread.draft"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(accept.exists)
        XCTAssertFalse(app.buttons["thread.decline"].exists)
        XCTAssertEqual(writes(app).count, 1)
    }
}
