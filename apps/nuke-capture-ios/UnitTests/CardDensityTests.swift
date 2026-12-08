// CardDensityTests.swift — which zones a card prints at the size it is drawn (card_density_steps × the doctrine's
// density ranks), and the built-in copy against the migrations.

import XCTest
import SwiftUI
@testable import NukeCapture

@MainActor
final class CardDensityTests: XCTestCase {
    private let session = SessionStore()
    private func kitWidth(_ pt: CGFloat) -> CGFloat { pt / 63 }

    func testStepsBySize() {
        let r = CardDensity.builtIn
        XCTAssertEqual(CardDensity.step(u: kitWidth(380), in: r).step_key, "full")   // real size
        XCTAssertEqual(CardDensity.step(u: kitWidth(340), in: r).step_key, "full")   // short screen
        XCTAssertEqual(CardDensity.step(u: kitWidth(240), in: r).step_key, "mid")
        XCTAssertEqual(CardDensity.step(u: kitWidth(180), in: r).step_key, "thumb")  // Duo cover screen
    }

    func testTheThumbKeepsTheDecisionAndDropsTheRest() {
        let r = CardDensity.builtIn
        let thumb = CardDensity.step(u: kitWidth(180), in: r)
        let printed = r.ranks.filter { $0.value <= thumb.max_density_rank }.keys.sorted()
        XCTAssertEqual(printed, ["analysis", "art", "name", "price", "source", "state"])
        XCTAssertEqual(r.ranks["source"], 1)
        XCTAssertTrue(thumb.compact_analysis)
    }

    /// The built-in ranks and steps must say what the migrations say.
    func testBuiltInMatchesTheMigrations() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("supabase/migrations")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        guard let file = files.first(where: { $0.hasSuffix("_card_density_steps.sql") }) else {
            throw XCTSkip("the density migration is not in this checkout")
        }
        let sql = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8).replacingOccurrences(of: " ", with: "")
        for s in CardDensity.builtIn.steps {
            let needle = "('\(s.step_key)',\(String(format: "%.2f", s.min_pt_per_mm)),\(s.max_density_rank),\(s.compact_analysis),"
            XCTAssertTrue(sql.contains(needle), "step \(s.step_key) differs from the migration")
        }
        XCTAssertTrue(sql.contains("SETdensity_rank=3WHEREzone_key='engagement'"))
    }

    /// A Craigslist ask built on a fixture car: no clock, an asking price, where it is and what the listing claims.
    static func ask(_ key: String = "stages") -> TradingCardPrint {
        let o = TradingCardFixtures.car(key).print
        let item = ExploreFeedItem(id: "ask:" + (o.item.vehicleId?.uuidString ?? key), kind: .classified, title: o.item.title,
                                   image: nil, amount: 12_500, amountLabel: "Asking", endsAt: nil, source: "Craigslist",
                                   location: "Las Vegas, NV", facts: "201,000 mi · clean title · UNSPECIFIED",
                                   seen: "seen Dec 4, 2026", vehicleId: o.item.vehicleId, year: o.item.year, make: o.item.make,
                                   model: o.item.model, link: nil)
        return TradingCardPrint(item: item, face: o.face, foil: o.foil, rail: nil)
    }

    /// The live fixture with a similar-sales band under it (p10 18,000, p50 24,000, p90 32,000, 41 sales), so the
    /// band's verdict, bar and ladder print.
    static func banded() -> TradingCardPrint {
        let o = TradingCardFixtures.car("creature").print
        var item = o.item
        item.band = LiveAuction.Band(p10: 18_000, p50: 24_000, p90: 32_000, tier: "b", comps: 41)
        return TradingCardPrint(item: item, face: o.face, foil: o.foil, rail: ExplorePriceRail.make(item: item, estimate: nil, fresh: false))
    }

    /// Renders every frame, on a live lot and a Craigslist ask, at 180, 240 and 380 pt to CARD_RENDER_DIR, to look at;
    /// skipped without it.
    func testRenderAtEachStep() throws {
        guard let out = ProcessInfo.processInfo.environment["CARD_RENDER_DIR"] else { throw XCTSkip("CARD_RENDER_DIR unset") }
        let live = TradingCardFixtures.car("creature").print
        for frame in TradingCardFrame.allCases {
            for (kind, print) in [("live", live), ("banded", Self.banded()), ("ask", Self.ask())] {
                for w in [180.0, 240.0, 380.0] {
                    let view = TradingCardSample(frame: frame, print: print, photo: nil)
                        .frame(width: w, height: w * 88 / 63)
                    let r = ImageRenderer(content: view.environmentObject(session))
                    r.scale = 3
                    let data = try XCTUnwrap(r.uiImage?.pngData())
                    try data.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(frame.rawValue)-\(kind)-\(Int(w)).png"))
                }
            }
        }
    }

    /// Every frame lays out at every step (the Duo cover, the mid step, a short screen, real size) on a live lot, a
    /// banded lot and an ask. A frame printing a zone it does not declare fails CardKit.checkDeclared here.
    func testEveryFrameRendersAtEveryStep() throws {
        for frame in TradingCardFrame.allCases {
            for print in [TradingCardFixtures.car("creature").print, Self.banded(), Self.ask()] {
                for w in [180.0, 240.0, 340.0, 380.0] {
                    let r = ImageRenderer(content: TradingCardSample(frame: frame, print: print, photo: nil)
                        .environmentObject(session).frame(width: w, height: w * 88 / 63))
                    XCTAssertNotNil(r.uiImage, "\(frame.rawValue) at \(Int(w)) pt")
                }
            }
        }
    }

    /// The doctrine in the four drawn frames' source, as Tech and House print it: zones gated by the size step, LIVE
    /// and its clock on one plate, the set words from the cohort (never a named set), no "Photo" before the venue's
    /// mark, no crawler's seen date, no "Live on …" filler repeating the state and the source.
    func testTheFourFramesFollowTheDoctrine() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NukeCapture/TradingCard.swift")
        let src = try String(contentsOf: file, encoding: .utf8)
        for name in ["CreatureFrame", "BattleFrame", "StagesFrame", "ArcaneFrame"] {
            let start = try XCTUnwrap(src.range(of: "private struct \(name): View {"), name)
            let rest = src[start.upperBound...]
            let end = rest.range(of: "\n// MARK: ")?.lowerBound ?? rest.endIndex
            let body = String(rest[..<end])
            for must in ["k.prints(", "CardStatePlate(", "k.setText(", "k.printedEngagement", "k.densityStep.compact_analysis"] {
                XCTAssertTrue(body.contains(must), "\(name) lacks \(must)")
            }
            for never in ["p.setLine", "prefix: \"Photo\"", "\"Photo · ", "item.seen", "on \\(p.item.source)"] {
                XCTAssertFalse(body.contains(never), "\(name) prints \(never)")
            }
        }
    }

    /// A claim written as a placeholder ("UNSPECIFIED") never prints in the claims line.
    func testThePlaceholderClaimDoesNotPrint() {
        XCTAssertEqual(Self.ask().note, "201,000 mi · clean title")
    }
}
