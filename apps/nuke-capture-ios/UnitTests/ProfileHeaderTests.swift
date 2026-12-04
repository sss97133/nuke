// ProfileHeaderTests.swift — the profile header says what the record holds and no more.
//
// get_user_producer_signals sums work_sessions of every status (for the owner on 2026-11-09:
// 1,914 sessions, 4 owner-confirmed, 661 derived or auto-inferred), so hours read "logged,
// unconfirmed", never "proven". The organization list says what it shows: warm relations, or the
// dormant fallback, and a missing last contribution is unknown, never "nothing".

import XCTest
@testable import NukeCapture

final class ProfileHeaderTests: XCTestCase {
    func testIdentityArtworkFixtureIsReadOnlyAndDecodes() throws {
        XCTAssertTrue(FixtureBackend.isReader("vehicle_identity_artwork"))
        XCTAssertFalse(FixtureBackend.isReader("vehicle_unknown_write"))
        var request = URLRequest(url: FixtureBackend.baseURL.appendingPathComponent("rest/v1/rpc/vehicle_identity_artwork"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["p_vehicle_id": FixtureBackend.navigationVehicleId])
        let (status, body) = FixtureBackend.respond(request)
        XCTAssertEqual(status, 200)
        let artwork = try JSONDecoder().decode(IdentityArtworkRead.self, from: body)
        XCTAssertTrue(artwork.marks.isEmpty)
    }

    private func signals(_ json: String) throws -> ProducerSignals {
        try JSONDecoder().decode(ProducerSignals.self, from: Data(json.utf8))
    }

    private let owner = """
    {"last_worked":"2026-06-20","worked_today":false,"work_days_total":810,"work_days_year":92,
     "hours_total":1446,"hours_year":151,"current_streak":0,"longest_streak":26,
     "images_total":29749,"images_analyzed":185,"images_today":0,"active_today":false}
    """

    func testHoursReadLoggedAndUnconfirmedNeverProven() throws {
        let p = try signals(owner)
        let stat = try XCTUnwrap(ProfileHeaderCopy.hoursYearStat(p))
        XCTAssertEqual(stat.value, "\(151.formatted())h")
        XCTAssertEqual(stat.label, "logged this year · unconfirmed")

        let fleet = ProfileHeaderCopy.fleetLine(owned: 2, p)
        XCTAssertEqual(fleet, "2 owned · \(1446.formatted())h logged, unconfirmed · 810 logged days")
        for line in [stat.label, fleet] {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("proven"), line)
            XCTAssertFalse(line.localizedCaseInsensitiveContains("confirmed") && !line.contains("unconfirmed"), line)
        }
    }

    func testNoHoursOnRecordShowsNoHoursChip() throws {
        let p = try signals(#"{"hours_year":0,"hours_total":null,"work_days_total":null}"#)
        XCTAssertNil(ProfileHeaderCopy.hoursYearStat(p))
        XCTAssertEqual(ProfileHeaderCopy.fleetLine(owned: 1, p), "1 owned")
    }

    func testActivityLineIsHonestWhenIdle() throws {
        XCTAssertEqual(ProfileHeaderCopy.activityLine(try signals(owner)), "Last worked 2026-06-20")
        XCTAssertEqual(ProfileHeaderCopy.activityLine(try signals(#"{"worked_today":true}"#)), "Worked today")
        XCTAssertEqual(ProfileHeaderCopy.activityLine(try signals(#"{"active_today":true,"images_today":0}"#)), "Active today")
        XCTAssertEqual(ProfileHeaderCopy.activityLine(try signals("{}")), "No work logged yet")
    }

    private func rows(_ states: [(String, String?)]) throws -> [OrgAffiliationsSection.Row] {
        let items = states.enumerated().map { (pair: (offset: Int, element: (String, String?))) -> String in
            let i = pair.offset, s = pair.element
            let last = s.1.map { "\"\($0)\"" } ?? "null"
            return """
            {"organization_id":"00000000-0000-4000-8000-00000000000\(i)","name":"Org \(i)","type":"other","role":"technician",
             "start_date":null,"relation":{"weight":0,"state":"\(s.0)","last_contribution_at":\(last),"contributions_24h":0}}
            """
        }
        struct Payload: Decodable { let relations: [OrgAffiliationsSection.Row] }
        return try JSONDecoder().decode(Payload.self, from: Data(#"{"relations":[\#(items.joined(separator: ","))]}"#.utf8)).relations
    }

    func testOrganizationsFooterNamesWhatIsShown() throws {
        let warm = try rows([("live", "2026-11-09T20:00:00+00:00"), ("stalling", "2026-11-09T08:00:00+00:00")])
        XCTAssertTrue(OrgAffiliationsSection.footer(warm).hasPrefix("Live and stalling relations"))

        let dormant = try rows([("dormant", "2026-11-08T08:00:00+00:00"), ("dormant", "2026-11-08T07:00:00+00:00")])
        let footer = OrgAffiliationsSection.footer(dormant)
        XCTAssertFalse(footer.contains("Active relations only"))
        XCTAssertTrue(footer.contains("dormant"))
    }

    func testMissingLastContributionIsUnknownNotNothing() throws {
        let r = try rows([("dormant", nil)])[0]
        XCTAssertEqual(OrgAffiliationsSection.lastContribution(r.relation), "last contribution unknown")
        XCTAssertFalse(OrgAffiliationsSection.lastContribution(r.relation).contains("nothing"))
    }
}

/// Regression cases from the vehicle profile: slow intent must restore controls,
/// photo density must stay navigable, and an older spec reader must not repeat or
/// contradict fields the header already owns.
final class VehicleProfileInteractionTests: XCTestCase {
    func testToolbarInsetFeedbackCannotUndoTheGestureDecision() {
        var state = VehicleHeaderScrollState()
        state.observe(from: 400, to: 432, interacting: true, accessible: false)
        XCTAssertTrue(state.isHidden)
        // A bar transition changes offset/inset in separate callbacks. These
        // recorded-size layout movements are not a second finger gesture.
        state.observe(from: 432, to: 362, interacting: true, accessible: false)
        XCTAssertTrue(state.isHidden)

        state.beginGesture() // A new drag can also interrupt deceleration before idle.
        state.observe(from: 362, to: 350, interacting: true, accessible: false)
        XCTAssertFalse(state.isHidden)
        let feedback: [(CGFloat, CGFloat)] = [(350, 419), (419, 350), (350, 421), (421, 350)]
        for (old, new) in feedback {
            state.observe(from: old, to: new, interacting: true, accessible: false)
            XCTAssertFalse(state.isHidden, "Toolbar layout cannot hide controls restored by this stroke")
        }

        state.beginGesture()
        state.observe(from: 350, to: 382, interacting: true, accessible: false)
        XCTAssertTrue(state.isHidden, "A new deliberate forward stroke can hide the controls again")
    }

    func testMovementWithoutAVisibilityChangeDoesNotConsumeTheGesture() {
        var state = VehicleHeaderScrollState()
        state.observe(from: 400, to: 388, interacting: true, accessible: false)
        state.observe(from: 388, to: 420, interacting: true, accessible: false)
        XCTAssertTrue(state.isHidden)
        state.beginGesture()
        state.observe(from: 420, to: 460, interacting: true, accessible: false)
        state.observe(from: 460, to: 448, interacting: true, accessible: false)
        XCTAssertFalse(state.isHidden)
    }

    func testSlowReverseRestoresControlsWithoutReturningToTop() {
        var state = VehicleHeaderScrollState()
        // Many one-point updates model a slow drag, not a velocity-triggered flick.
        for offset in 400..<432 {
            state.observe(from: CGFloat(offset), to: CGFloat(offset + 1), interacting: true, accessible: false)
        }
        XCTAssertTrue(state.isHidden)
        state.endGesture()
        for offset in stride(from: 432, to: 420, by: -1) {
            state.observe(from: CGFloat(offset), to: CGFloat(offset - 1), interacting: true, accessible: false)
        }
        XCTAssertFalse(state.isHidden, "A gentle reverse gesture deep in the record must restore Done and the actions")
    }

    func testSmallDirectionChangesDoNotAccumulateIntoAccidentalHiding() {
        var state = VehicleHeaderScrollState()
        for _ in 0..<20 {
            state.observe(from: 400, to: 404, interacting: true, accessible: false)
            state.observe(from: 404, to: 400, interacting: true, accessible: false)
        }
        XCTAssertFalse(state.isHidden)
        state.observe(from: 400, to: 420, interacting: true, accessible: false)
        state.endGesture()
        state.observe(from: 420, to: 440, interacting: true, accessible: false)
        XCTAssertFalse(state.isHidden, "Separate small gestures must not add up after the finger lifts")
    }

    func testProgrammaticPhotoReflowAndDecelerationDoNotHideControls() {
        var state = VehicleHeaderScrollState()
        state.observe(from: 200, to: 1200, interacting: false, accessible: false)
        XCTAssertFalse(state.isHidden, "Photo reflow or a programmatic jump is not intent to hide navigation")
    }

    func testTopTapAndAccessibilityRestoreControls() {
        var state = VehicleHeaderScrollState()
        state.observe(from: 400, to: 500, interacting: true, accessible: false)
        XCTAssertTrue(state.isHidden)
        state.reveal()
        XCTAssertFalse(state.isHidden, "The quiet header reveal affordance must work without moving the record")

        state.observe(from: 400, to: 500, interacting: true, accessible: false)
        state.observe(from: 500, to: 0, interacting: false, accessible: false)
        XCTAssertFalse(state.isHidden, "Returning to the top always restores navigation")

        state.observe(from: 400, to: 500, interacting: true, accessible: false)
        state.observe(from: 500, to: 501, interacting: false, accessible: true)
        XCTAssertFalse(state.isHidden, "VoiceOver must not inherit hidden controls")
        state.observe(from: 501, to: 1500, interacting: true, accessible: true)
        XCTAssertFalse(state.isHidden)
    }

    func testPinchAndSpreadHaveOppositeBoundedEffects() {
        XCTAssertGreaterThan(VehicleGalleryDensity.columns(start: 3, magnification: 0.6), 3)
        XCTAssertLessThan(VehicleGalleryDensity.columns(start: 3, magnification: 1.6), 3)
        for start in VehicleGalleryDensity.steps {
            XCTAssertEqual(VehicleGalleryDensity.columns(start: start, magnification: 0.00001), 6)
            XCTAssertEqual(VehicleGalleryDensity.columns(start: start, magnification: 10000), 2)
            XCTAssertEqual(VehicleGalleryDensity.columns(start: start, magnification: 1), start)
        }
    }

    func testCancelledOrInvalidPinchPreservesTheDensity() {
        for input in [CGFloat.nan, .infinity, -.infinity, 0, -1] {
            XCTAssertEqual(VehicleGalleryDensity.columns(start: 4, magnification: input), 4)
        }
        // Magnification is relative to gesture start: repeated updates do not
        // repeatedly advance density while the fingers are held still.
        let expected = VehicleGalleryDensity.columns(start: 3, magnification: 0.6)
        for _ in 0..<20 {
            XCTAssertEqual(VehicleGalleryDensity.columns(start: 3, magnification: 0.6), expected)
        }
    }

    private func record(facets: [String] = [], gaps: [String] = [], description: String? = nil) throws -> ProfileRead {
        let claims = facets.map { dimension in
            """
            {"dimension":"\(dimension)","label":"Recorded value","member":{"value":"Recorded value","source":{"kind":"listing"},"trust":0.6}}
            """
        }.joined(separator: ",")
        let missing = gaps.map { #"{"dimension":"\#($0)","label":"\#($0)"}"# }.joined(separator: ",")
        let descriptionJSON: String
        if let description {
            let encoded = String(data: try JSONEncoder().encode(description), encoding: .utf8)!
            descriptionJSON = #", "description":{"text":\#(encoded),"length":\#(description.count),"source":{"kind":"listing"}}"#
        } else { descriptionJSON = "" }
        let json = """
        {"vehicle_id":"00000000-0000-4000-8000-000000000001","viewer":"anon","read_at":"2026-12-03T00:00:00Z",
         "sections":[{"kind":"strip","coverage":{"n":0,"of":0,"grain":"facts attributed","as_of":null},
         "facets":[\(claims)],"gaps":[\(missing)]}]\(descriptionJSON)}
        """
        return try JSONDecoder().decode(ProfileRead.self, from: Data(json.utf8))
    }

    func testPaintAndEngineAliasesDoNotRepeatBelowHeader() throws {
        let read = try record(facets: ["paint", "engine"])
        let owned = VehicleDetailView.ownedSpecFields(read: read)
        XCTAssertTrue(Set(["paint", "color", "exterior_color", "engine", "engine_type", "engine_size"]).isSubset(of: owned))
        XCTAssertFalse(owned.contains("axle_ratio"), "An unrelated supported spec must remain available")
    }

    func testHeaderTrimGapCannotBeBackfilledByAnOlderUnqualifiedSpec() throws {
        let read = try record(gaps: ["trim"])
        XCTAssertTrue(VehicleDetailView.ownedSpecFields(read: read).contains("trim"))
        XCTAssertEqual(read.strip?.gaps.first?.dimension, "trim")
        XCTAssertNil(read.strip?.gaps.first?.lead, "Deduplication must not invent a trim claim")
    }

    func testDescriptionIsSuppressedOnlyWhenHeaderActuallyContainsIt() throws {
        XCTAssertTrue(VehicleDetailView.ownedSpecFields(read: try record(description: "An attributed description.")).contains("description"))
        XCTAssertFalse(VehicleDetailView.ownedSpecFields(read: try record()).contains("description"))
        XCTAssertFalse(VehicleDetailView.ownedSpecFields(read: try record(description: " \n ")).contains("description"))
        XCTAssertFalse(VehicleDetailView.ownedSpecFields(read: try record()).contains("color"))
        XCTAssertEqual(VehicleDetailView.ownedSpecFields(read: nil), [], "A failed profile read must retain the legacy evidence path")
    }
}
