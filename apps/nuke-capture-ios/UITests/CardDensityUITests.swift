import XCTest

/// Every card frame at the size a two-across browse cell draws it (189 pt, the thumb step of card_density_steps) and
/// at the mid step (250 pt): only the zones the step allows print, every printed text and zone sits inside the card,
/// and no two zones lie over each other. The page is DebugCardHost's fixture sheet: one fixture car in all six frames.
/// What this cannot see is an ellipsis or a word broken across lines (a label reads whole to a UI test); the unit
/// measurement in CardCompactTests and the screenshots in the PR cover those.
final class CardDensityUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }

    private let frames = ["creature", "battle", "stages", "tech", "house", "arcane"]

    /// Frame zones above the mid step's rank (specs and the claims, the set's words are not a zone of their own) and
    /// the zones the doctrine does not rank, which print on a full-size card only.
    private let aboveMid = ["bar", "counts", "seller", "title", "cylinders", "specs", "flavor", "info", "cost", "combo",
                            "mana", "type", "pt", "credit"]
    /// Ranked 3 to 5: engagement, the figure (a frame's `figure` or `level`) and the make.
    private let aboveThumb = ["engagement", "figure", "level", "make"]

    func testEveryFrameInATwoAcrossCellPrintsOnlyTheThumbZonesInsideTheCard() throws {
        try check(width: 189, forbidden: aboveMid + aboveThumb)
    }

    func testEveryFrameAtTheMidStepPrintsNoSpecsAndStaysInsideTheCard() throws {
        try check(width: 250, forbidden: aboveMid)
    }

    // The feed rows no open fixture lot covers (TradingCardFixtures.print(_:as:)), each in a two-across cell.
    func testANoReserveLotInATwoAcrossCellStaysInsideTheCard() throws {
        try check(width: 189, forbidden: aboveMid + aboveThumb, state: "no_reserve")
    }

    func testAnAskInATwoAcrossCellPrintsNoClaimsAndStaysInsideTheCard() throws {
        try check(width: 189, forbidden: aboveMid + aboveThumb, state: "ask")
    }

    func testALotWithItsStatusUnknownInATwoAcrossCellStaysInsideTheCard() throws {
        try check(width: 189, forbidden: aboveMid + aboveThumb, state: "unknown")
    }

    func testALotInItsLastHourInATwoAcrossCellStaysInsideTheCard() throws {
        try check(width: 189, forbidden: aboveMid + aboveThumb, state: "last_hour")
    }

    private func check(width: Int, forbidden: [String], state: String = "") throws {
        let app = XCUIApplication()
        app.launchArguments = ["-NukeFixtureBackend", "1", "-NukeFixturePersona", "visitor"]
        // The Corvette's model line is the longest the fixtures carry ("Corvette Convertible L68 427/400").
        app.launchEnvironment = ["NUKE_DEBUG_SCREEN": "cards", "NUKE_DEBUG_CARD_FIXTURE": "tech",
                                 "NUKE_DEBUG_CARD_WIDTH": String(width),
                                 "NUKE_DEBUG_CARD_CASE": state]
        app.launch()
        waitForForeground(app)
        for frame in frames {
            let card = app.descendants(matching: .any)["trading-card-\(frame)"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 20), "\(frame): \(app.debugDescription)")
            let snap = try card.snapshot()
            // The card's outline (DebugCardHost marks it): the card element's own frame also spans its clipped photo.
            let outline = app.descendants(matching: .any)["card-box-\(frame)"].firstMatch
            XCTAssertTrue(outline.exists, "\(frame): no card outline")
            let box = outline.frame
            XCTAssertEqual(box.width, CGFloat(width), accuracy: 1, frame)
            XCTAssertEqual(box.height, CGFloat(width) * 88 / 63, accuracy: 1.5, frame)
            var parts: [XCUIElementSnapshot] = []
            func walk(_ node: XCUIElementSnapshot) { for child in node.children { parts.append(child); walk(child) } }
            walk(snap)

            let zones = parts.filter { $0.identifier.hasPrefix("card-zone-") }
            XCTAssertFalse(zones.isEmpty, "\(frame) at \(width) pt prints no zone")
            for id in forbidden {
                XCTAssertFalse(zones.contains { $0.identifier == "card-zone-\(id)" }, "\(frame) at \(width) pt prints \(id)")
            }
            XCTAssertFalse(parts.contains { $0.identifier == "card-facts" }, "\(frame) at \(width) pt prints the claims line")

            // Nothing printed leaves the card: every text and zone, to the point.
            let room = box.insetBy(dx: -1, dy: -1)
            for part in parts where part.elementType == .staticText || part.elementType == .button {
                guard part.frame.width > 0, part.frame.height > 0 else { continue }
                XCTAssertTrue(room.contains(part.frame),
                              "\(frame) at \(width) pt: \(part.identifier) \"\(part.label)\" \(part.frame) leaves the card \(box)")
            }
            // No zone over another.
            for (i, a) in zones.enumerated() {
                for b in zones.dropFirst(i + 1) {
                    let over = a.frame.intersection(b.frame)
                    XCTAssertTrue(over.isNull || over.width < 2 || over.height < 2,
                                  "\(frame) at \(width) pt: \(a.identifier) \(a.frame) lies over \(b.identifier) \(b.frame)")
                }
            }
        }
    }
}
