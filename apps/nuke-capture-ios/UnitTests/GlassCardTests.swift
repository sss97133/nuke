import XCTest
import SwiftUI
@testable import NukeCapture

/// The glass card's file and the phone's tilt: every part can be drawn, every piece has something to show, and the shader
/// programs the scene asks for are in the app.
final class GlassCardTests: XCTestCase {
    private func face() async throws -> GlassCardFace {
        let read = await GlassCardFace.named("dark-metal")
        return try XCTUnwrap(read, "glass-card-dark-metal.json is missing from the app or no longer reads")
    }

    func testEveryPartCanBeDrawn() async throws {
        let f = try await face(), card = CGRect(origin: .zero, size: f.size).insetBy(dx: -0.5, dy: -0.5)
        XCTAssertLessThan(f.regions.count, 256, "a part's number is one byte in the maps")
        XCTAssertEqual(f.regions.map(\.level).filter { $0 == 0 }.count, 1, "one sheet")
        XCTAssertEqual(f.regions.first?.level, 0, "the shader takes part 1 for the sheet")
        for r in f.regions {
            let name = "\(r.piece) \(r.key)"
            XCTAssertFalse(r.outline.isEmpty, name)
            XCTAssertTrue(card.contains(r.outline.boundingRect), name)
            XCTAssertTrue((0 ... 3).contains(r.level), name)
            XCTAssertEqual(r.rows.count, 7, name)
            XCTAssertEqual(r.run.count, 64, name)
            XCTAssertEqual(r.runAt.count, r.runInk.count, name)
            if r.fill != .picture { XCTAssertGreaterThan(r.runInk.count, 1, name) }
            // A division by zero on the way would leave a number the shader cannot use.
            for four in r.rows + r.run { XCTAssertTrue(four.x.isFinite && four.y.isFinite && four.z.isFinite && four.w.isFinite, name) }
        }
        for t in f.letters {
            XCTAssertFalse(t.outlines.isEmpty, t.piece)
            for o in t.outlines { XCTAssertFalse(o.isEmpty, t.piece) }
            XCTAssertTrue(t.ink != nil || t.run != nil, t.piece)
        }
    }

    func testEveryPieceHasSomethingToShowInItsOwnBox() async throws {
        let f = try await face(), drawn = Set(f.regions.map(\.piece)).union(f.letters.map(\.piece))
        XCTAssertEqual(Set(f.pieces.map(\.id)), drawn)
        XCTAssertEqual(Set(f.pieces.map(\.id)).count, f.pieces.count)
        XCTAssertTrue(Set(f.panes.map(\.piece)).isSubset(of: drawn))
        for p in f.pieces {
            XCTAssertTrue((1 ... 34).contains(p.zone), p.id)
            XCTAssertFalse(p.finish.isEmpty, p.id)
            XCTAssertTrue(f.window(of: p).contains(p.frame), p.id)
            let box = p.frame.insetBy(dx: -0.1, dy: -0.1)
            for r in f.regions where r.piece == p.id && r.level > 0 { XCTAssertTrue(box.contains(r.outline.boundingRect), "\(p.id) \(r.key)") }
            for t in f.letters where t.piece == p.id { for o in t.outlines { XCTAssertTrue(box.contains(o.boundingRect), p.id) } }
        }
    }

    func testTheColourRunEndsOnItsOwnInks() async throws {
        let f = try await face(), tray = try XCTUnwrap(f.regions.first { $0.piece == "tray" })
        for (step, ink) in [(tray.run[0], tray.runInk[0]), (tray.run[63], tray.runInk[tray.runInk.count - 1])] {
            let off = step - SIMD4(ink, 1)
            XCTAssertLessThan(max(abs(off.x), abs(off.y), abs(off.z)), 1e-5)
        }
        XCTAssertEqual(GlassCardFace.linear("#FFFFFF"), SIMD3(1, 1, 1))
        XCTAssertEqual(GlassCardFace.linear("#000000"), SIMD3(0, 0, 0))
    }

    /// Fails when a shader function is renamed or no longer compiles for the names the scene asks for.
    func testAPieceIsWorkedOut() async throws {
        let f = try await face(), mark = try XCTUnwrap(f.pieces.first { $0.id == "kind" })
        XCTAssertNotNil(GlassCardEngine.shared)
        let scene = try XCTUnwrap(GlassCardScene(face: f, pieces: [mark.id], window: f.window(of: mark), scale: 20))
        XCTAssertEqual(scene.width, Int((f.window(of: mark).width * 20).rounded()))
    }

    /// One degree of the phone is one degree of the card: rolled right, the right side goes away; pitched up, the top comes nearer.
    func testTheCardLeansWithThePhone() {
        XCTAssertEqual(GlassCardTilt.lean(for: FoilLight.rest), GlassCardView.rest)
        let eight = CGFloat(8 * Double.pi / 180)
        let leaned = GlassCardTilt.lean(for: CGPoint(x: FoilLight.rest.x + eight * 4, y: FoilLight.rest.y + eight * 4)) - GlassCardView.rest
        XCTAssertEqual(leaned.x, 8, accuracy: 0.001)
        XCTAssertEqual(leaned.y, -8, accuracy: 0.001)
    }
}
