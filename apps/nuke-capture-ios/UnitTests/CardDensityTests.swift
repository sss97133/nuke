// CardDensityTests.swift — which zones a card prints at the size it is drawn (card_density_steps × the doctrine's
// density ranks), and the built-in copy against the migrations.

import XCTest
import SwiftUI
@testable import NukeCapture

@MainActor
final class CardDensityTests: XCTestCase {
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

    /// Renders the fixture cars at 180, 240 and 380 pt to CARD_RENDER_DIR, to look at; skipped without it.
    func testRenderAtEachStep() throws {
        guard let out = ProcessInfo.processInfo.environment["CARD_RENDER_DIR"] else { throw XCTSkip("CARD_RENDER_DIR unset") }
        for key in ["tech", "house", "set_speckle"] {
            let car = TradingCardFixtures.car(key)
            for w in [180.0, 240.0, 380.0] {
                let view = TradingCardSample(frame: car.frame, print: car.print, photo: nil)
                    .frame(width: w, height: w * 88 / 63)
                let r = ImageRenderer(content: view)
                r.scale = 3
                let data = try XCTUnwrap(r.uiImage?.pngData())
                try data.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(key)-\(Int(w)).png"))
            }
        }
    }
}
