import Metal
import XCTest
import SwiftUI
@testable import NukeCapture

/// The glass card's file, a car's rows made into its card, and the phone's tilt: every part can be drawn, every piece has something
/// to show, and the shader programs the scene asks for are in the app.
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

    // MARK: A car's own card

    /// Fixtures/glass-card-rows.json: the rows of a small card with every kind of layer a rule can ask for, and what the renderer the
    /// rules were designed with makes of them.
    private struct Made: Decodable {
        struct Part: Decodable {
            let key, kind, fill, ridge, form: String
            let level: Int
            let box: [CGFloat]?, area: CGFloat?
            let fillAt, ridgeAt, formAt, bevel: [Float]
            let ink: [GlassCardRows.Stop]
            let clear, milk: Float, seam, height: Float?
        }
        struct Words: Decodable { let piece: String, box: [CGFloat], edgeWidth: CGFloat }
        let card: GlassCardRows, regions: [Part], letters: [Words]
    }

    private func made() throws -> Made {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "glass-card-rows", withExtension: "json"))
        return try JSONDecoder().decode(Made.self, from: Data(contentsOf: url))
    }

    /// A photo of nothing in particular, 600 x 400: a sky over a ground with a dark shape in the middle, and that shape cut out.
    private func photo() throws -> (image: CGImage, cut: GlassCardCut) {
        let w = 600, h = 400, body = CGRect(x: 150, y: 140, width: 300, height: 120)
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.setFillColor(red: 0.6, green: 0.7, blue: 0.9, alpha: 1)
        c.fill(CGRect(x: 0, y: 200, width: w, height: 200))
        c.setFillColor(red: 0.4, green: 0.5, blue: 0.3, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: 200))
        c.setFillColor(red: 0.1, green: 0, blue: 0, alpha: 1)
        c.fillEllipse(in: body)
        return (try XCTUnwrap(c.makeImage()), try XCTUnwrap(GlassCardCut(mask: mask(w, h, body), w / 2 + 2, h / 2 + 2, step: 2)))
    }

    /// An ellipse as a mask at half size, with one empty point all round it.
    private func mask(_ w: Int, _ h: Int, _ body: CGRect) -> [Float] {
        let mw = w / 2 + 2, mh = h / 2 + 2
        return (0 ..< mw * mh).map { i in
            let x = (CGFloat(i % mw) - 0.5) * 2, y = (CGFloat(i / mw) - 0.5) * 2
            guard i % mw > 0, i % mw < mw - 1, i / mw > 0, i / mw < mh - 1 else { return 0 }
            return hypot((x - body.midX) / (body.width / 2), (y - body.midY) / (body.height / 2)) < 1 ? 1 : 0
        }
    }

    func testRowsMakeThePartsTheRulesWereDesignedWith() throws {
        let want = try made(), face = try XCTUnwrap(GlassCardMaker.face(want.card, ground: nil, rain: []))
        // Without a photo there is no car; every other part is there, in painter's order.
        let parts = want.regions.filter { $0.box != nil }
        XCTAssertEqual(face.regions.map(\.key), parts.map(\.key))
        for (r, p) in zip(face.regions, parts) {
            let b = r.outline.cgPath.boundingBoxOfPath, box = p.box ?? []
            for (got, asked) in zip([b.minX, b.minY, b.maxX, b.maxY], box) { XCTAssertEqual(got, asked, accuracy: 0.02, p.key) }
            XCTAssertEqual(area(r.outline.cgPath), p.area ?? 0, accuracy: max(0.05, (p.area ?? 0) * 0.02), p.key)
            XCTAssertEqual([r.kind.rawValue, r.fill.rawValue, r.ridge.rawValue, r.form.rawValue], [p.kind, p.fill, p.ridge == "none" ? "smooth" : p.ridge, p.form], p.key)
            for (got, asked) in [(r.fillAt, p.fillAt), (r.ridgeAt, p.ridgeAt), (r.formAt, p.formAt), (r.bevel, p.bevel)] {
                XCTAssertEqual(got.count, asked.count, p.key)
                for (one, other) in zip(got, asked) { XCTAssertEqual(one, other, accuracy: 0.02, p.key) }
            }
            XCTAssertEqual([r.level, Int((r.clear * 100).rounded()), Int((r.milk * 100).rounded())], [p.level, Int((p.clear * 100).rounded()), Int((p.milk * 100).rounded())], p.key)
            XCTAssertEqual(r.height ?? -1, p.height ?? -1, accuracy: 1e-5, p.key)
            XCTAssertEqual(r.seam ?? -1, p.seam ?? -1, accuracy: 1e-5, p.key)
            XCTAssertEqual(r.runInk.first, p.ink.first.map { GlassCardFace.linear($0.ink) }, p.key)
            XCTAssertEqual(r.runInk.last, p.ink.last.map { GlassCardFace.linear($0.ink) }, p.key)
        }
        // A word that joins another is two pieces of lettering here too; the one that does not fit is left to the panel.
        XCTAssertEqual(face.letters.map(\.piece), want.letters.map(\.piece))
        for (t, w) in zip(face.letters, want.letters) {
            let b = t.outlines.dropFirst().reduce(t.outlines[0].cgPath.boundingBoxOfPath) { $0.union($1.cgPath.boundingBoxOfPath) }
            for (got, asked) in zip([b.minX, b.minY, b.maxX, b.maxY], w.box) { XCTAssertEqual(got, asked, accuracy: 0.02, w.piece) }
            XCTAssertEqual(t.edgeWidth, w.edgeWidth, w.piece)
        }
        XCTAssertEqual(face.title, "1964 Example Vantage AV, Bid, $41,250, 6 days left, from a seller who never says why it is sold, Mar 5")
    }

    /// What a path covers, by the winding rule, from its own flattened outline.
    private func area(_ path: CGPath) -> CGFloat {
        var large = CGAffineTransform(scaleX: 100, y: 100), sum: CGFloat = 0
        guard let whole = path.copy(using: &large)?.normalized(using: .winding).flattened(threshold: 0.5) else { return 0 }
        var from = CGPoint.zero, start = CGPoint.zero
        whole.applyWithBlock { e in
            switch e.pointee.type {
            case .moveToPoint:
                start = e.pointee.points[0]
                from = start
            case .addLineToPoint:
                let to = e.pointee.points[0]
                sum += from.x * to.y - to.x * from.y
                from = to
            case .closeSubpath:
                sum += from.x * start.y - start.x * from.y
                from = start
            default: break
            }
        }
        return abs(sum) / 2 / 10_000
    }

    func testAWordIsSetAsWideAsItIsMeasured() throws {
        let lettering = try XCTUnwrap(GlassCardLettering.shared)
        // Leaned, with a space in it; and with letters the file holds only in their plain form.
        for (word, slant) in [("NO RESERVE", 0.16), ("Škoda 1′ 2″", 0)] {
            let box = try XCTUnwrap(lettering.outline("name", word, cap: 1, foot: CGPoint(x: 10, y: 10), slant: slant).first).boundingBoxOfPath
            XCTAssertEqual(box.width, lettering.width("name", word, cap: 1), accuracy: 0.3, word)
            XCTAssertEqual(box.minX, 10, accuracy: 0.2, word)
        }
        XCTAssertEqual(lettering.width("name", "Škoda", cap: 1), lettering.width("name", "Skoda", cap: 1))
    }

    /// The two amounts have the same digits, so they are as wide as each other: a sign on their line keeps its size.
    func testANewBidKeepsTheGlass() throws {
        let card = try made().card
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "glass-card-rows", withExtension: "json"))
        let moved = try JSONDecoder().decode(Made.self, from: Data(String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "$41,250", with: "$41,520").utf8)).card
        let named = try JSONDecoder().decode(Made.self, from: Data(String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "Vantage AV", with: "Vantage AT").utf8)).card
        let one = try XCTUnwrap(GlassCardMaker.face(card, ground: nil, rain: [])), two = try XCTUnwrap(GlassCardMaker.face(moved, ground: nil, rain: []))
        XCTAssertEqual(one.key, two.key)
        XCTAssertNotEqual(one.title, two.title)
        XCTAssertNotEqual(one.key, try XCTUnwrap(GlassCardMaker.face(named, ground: nil, rain: [])).key)
    }

    func testThePhotoIsPrintedWithTheCarWholeInItsPlace() throws {
        let card = try made().card, shot = try photo(), place = try XCTUnwrap(card.place)
        let g = try XCTUnwrap(GlassCardGround(photo: shot.image, key: "test", place: place, shades: card.shades ?? [], size: CGSize(width: 63, height: 88), cut: shot.cut))
        let car = g.car.boundingBoxOfPath
        XCTAssertTrue(g.isCut)
        XCTAssertTrue(place.insetBy(dx: -0.1, dy: -0.1).contains(car))
        XCTAssertEqual(max(car.width / place.width, car.height / place.height), 1, accuracy: 0.01)
        XCTAssertEqual(car.width / car.height, 2.5, accuracy: 0.05)

        // The dark car is in one picture and gone from the other; away from it the two are the same.
        let middle = CGPoint(x: car.midX, y: car.midY), beside = CGPoint(x: 2, y: car.midY)
        XCTAssertLessThan(light(g.picture, middle), 60)
        XCTAssertGreaterThan(light(g.scenery, middle), 200)
        XCTAssertEqual(light(g.picture, beside), light(g.scenery, beside))
        // The photo's colours run on to the card's edges, and the shade lies over the foot.
        XCTAssertGreaterThan(light(g.picture, CGPoint(x: 31, y: 1)), 300)
        XCTAssertLessThan(light(g.picture, CGPoint(x: 31, y: 87)), light(g.picture, CGPoint(x: 31, y: 55)) * 3 / 4)
    }

    /// Red, green and blue of one point, added up.
    private func light(_ t: MTLTexture, _ at: CGPoint) -> Int {
        var p = [UInt8](repeating: 0, count: 4)
        t.getBytes(&p, bytesPerRow: 4, from: MTLRegionMake2D(Int(at.x * GlassCardGround.px), Int(at.y * GlassCardGround.px), 1, 1), mipmapLevel: 0)
        return Int(p[0]) + Int(p[1]) + Int(p[2])
    }

    func testACarThePhotoCutsOffIsNotCutOut() {
        let w = 302, h = 202
        XCTAssertNotNil(GlassCardCut(mask: mask(600, 400, CGRect(x: 150, y: 140, width: 300, height: 120)), w, h, step: 2))
        XCTAssertNil(GlassCardCut(mask: mask(600, 400, CGRect(x: -100, y: 140, width: 300, height: 120)), w, h, step: 2), "cut off at the left")
        XCTAssertNil(GlassCardCut(mask: mask(600, 400, CGRect(x: 150, y: -60, width: 300, height: 120)), w, h, step: 2), "cut off at the head")
        XCTAssertNil(GlassCardCut(mask: mask(600, 400, CGRect(x: 280, y: 190, width: 40, height: 20)), w, h, step: 2), "a small thing far away")
        XCTAssertNil(GlassCardCut(mask: [Float](repeating: 0, count: w * h), w, h, step: 2), "nothing")
    }

    func testACardThisVersionCannotReadIsLeftOutAlone() throws {
        let id = UUID().uuidString.lowercased(), rows = #"[{"vehicle_id":"\#(id)","card":{"v":2}},{"vehicle_id":"\#(id)","card":null}]"#
        let read = try JSONDecoder().decode([VehicleCardRow].self, from: Data(rows.utf8))
        XCTAssertEqual(read.map { $0.card == nil }, [true, true])
    }

    func testAFingerFindsTheSmallPartNearIt() throws {
        let card = try made().card
        XCTAssertEqual(card.layer(at: CGPoint(x: 25, y: 61))?.zone, "price")
        XCTAssertEqual(card.layer(at: CGPoint(x: 25, y: 64))?.zone, "price", "a line of small print has room round it")
        XCTAssertEqual(card.layer(at: CGPoint(x: 31, y: 30))?.zone, "art")
        XCTAssertEqual(card.layer(at: CGPoint(x: 52, y: 62))?.zone, "rule")
        XCTAssertNil(card.layer(at: CGPoint(x: 31, y: 72)), "the board is the card itself")
        XCTAssertNil(card.layer(at: CGPoint(x: 31, y: 81)), "nothing is known of the house, so a tap there opens the car")
    }

    func testTheClockIsATimeOnTheLastDayAndADateBefore() throws {
        let ends = "2031-03-05T12:00:00.5+00:00", at = try XCTUnwrap(GlassCardRows.date(ends))
        XCTAssertEqual(GlassCardRows.clock(ends, now: at.addingTimeInterval(-86_400 * 3)), "Mar 5")
        XCTAssertTrue(try XCTUnwrap(GlassCardRows.clock(ends, now: at.addingTimeInterval(-3600))).hasSuffix("M"))
        XCTAssertNil(GlassCardRows.clock("soon", now: at))
    }
}
