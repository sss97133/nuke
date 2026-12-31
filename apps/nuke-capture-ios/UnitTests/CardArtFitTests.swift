// CardArtFitTests.swift — the art zone's photo_fit (card_zone_doctrine): the row as the app decodes it, the built-in
// copy against the migration, when a photo is fitted, and that only a trading card's art slot asks for it.

import XCTest
import SwiftUI
@testable import NukeCapture

@MainActor
final class CardArtFitTests: XCTestCase {
    private let session = SessionStore()
    func testTheArtRowDecodes() {
        func Row(zone_key: String, photo_fit: String?) -> CardZoneDoctrineRow {
            CardZoneDoctrineRow(zone_key: zone_key, density_rank: 1, photo_fit: photo_fit)
        }
        XCTAssertEqual(CardArtFit.decode([Row(zone_key: "art", photo_fit: "fit")]), .fit)
        XCTAssertEqual(CardArtFit.decode([Row(zone_key: "art", photo_fit: "fill")]), .fill)
        // No art row, a null, or a word this build does not know: nothing decoded, and the built-in row stands.
        XCTAssertNil(CardArtFit.decode([]))
        XCTAssertNil(CardArtFit.decode([Row(zone_key: "art", photo_fit: nil)]))
        XCTAssertNil(CardArtFit.decode([Row(zone_key: "art", photo_fit: "stretch")]))
        XCTAssertNil(CardArtFit.decode([Row(zone_key: "name", photo_fit: "fit")]))
    }

    func testTheRowDecodesFromTheWire() throws {
        let json = Data(#"[{"zone_key":"art","density_rank":1,"photo_fit":"fit"}]"#.utf8)
        XCTAssertEqual(CardArtFit.decode(try JSONDecoder().decode([CardZoneDoctrineRow].self, from: json)), .fit)
    }

    func testTheBuiltInIsFitAndMatchesTheMigration() throws {
        XCTAssertEqual(CardArtFit.builtIn, .fit)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("supabase/migrations")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        guard let file = files.first(where: { $0.hasSuffix("_card_zone_doctrine_photo_fit.sql") }) else {
            throw XCTSkip("the photo_fit migration is not in this checkout")
        }
        let sql = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        XCTAssertTrue(sql.contains("SET photo_fit = '\(CardArtFit.builtIn.rawValue)' WHERE zone_key = 'art'"))
    }

    /// A frame's own parts (bevel, name plate, slanted foot) take their reach out of the open part; the box does not shrink.
    func testAFramesReachComesOutOfTheOpenPart() {
        let box = CGSize(width: 630, height: 500)
        XCTAssertEqual(NukePhotoFit.open(box, inset: EdgeInsets()), box)
        XCTAssertEqual(NukePhotoFit.open(box, inset: EdgeInsets(top: 29, leading: 29, bottom: 104, trailing: 29)),
                       CGSize(width: 572, height: 367))
        // A reach that would leave nothing is not believed.
        XCTAssertEqual(NukePhotoFit.open(box, inset: EdgeInsets(top: 300, leading: 0, bottom: 300, trailing: 0)), box)
    }

    func testWhenAPhotoIsFitted() {
        // A 3:2 image in a square loses a sixth at each side under center fill.
        // Include ratios on both sides of the former 60% retained-area threshold.
        for shot: CGFloat in [0.59, 0.6, 0.61, 0.75, 1, 4.0 / 3, 1.5, 16.0 / 9, 3] {
            for box: CGFloat in [1, 1.5, 55.8 / 43.6] {
                XCTAssertTrue(NukePhotoFit.fits(whole: true, shot: shot, box: box))
                XCTAssertFalse(NukePhotoFit.fits(whole: false, shot: shot, box: box))
            }
        }
        XCTAssertFalse(NukePhotoFit.fits(whole: true, shot: 0, box: 1))
        XCTAssertFalse(NukePhotoFit.fits(whole: true, shot: 1, box: 0))
    }

    func testEveryFrameHasAStock() {
        XCTAssertEqual(TradingCardFrame.creature.stock(venue: nil), CardInk.paper)
        XCTAssertEqual(TradingCardFrame.house.stock(venue: nil), CardInk.paper)
        for frame in [TradingCardFrame.battle, .stages, .arcane, .tech] {
            XCTAssertEqual(frame.stock(venue: nil), CardInk.night, frame.rawValue)
        }
        XCTAssertNotEqual(TradingCardFrame.tech.stock(venue: .red), CardInk.night)
        XCTAssertEqual(TradingCardFrame.battle.stock(venue: .red), CardInk.night)
    }

    /// What a photo in the slot reads from the environment.
    private struct Probe: View {
        let seen: (Bool, Color?) -> Void
        @Environment(\.nukePhotoWholeSubject) private var whole
        @Environment(\.nukePhotoMatte) private var matte
        var body: some View { Color.clear.onAppear { seen(whole, matte) } }
    }

    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 252, height: 352)) {
        let c = UIHostingController(rootView: view.environmentObject(session).frame(width: size.width, height: size.height))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = c
        window.makeKeyAndVisible()
        c.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.isHidden = true
    }

    func testOnlyACardsArtSlotAsksForTheWholePhoto() {
        // Outside a card: the default, fill, with no stock.
        var outside: (Bool, Color?)?
        host(Probe { outside = ($0, $1) })
        XCTAssertEqual(outside?.0, false)
        XCTAssertNil(outside?.1)

        // Inside every frame's art slot: fit, on that frame's stock.
        let car = TradingCardFixtures.cars[0]
        for frame in TradingCardFrame.allCases {
            var inside: (Bool, Color?)?
            host(TradingCard(frame: frame, print: TradingCardFixtures.print(car)) { Probe { inside = ($0, $1) } })
            XCTAssertEqual(inside?.0, true, frame.rawValue)
            XCTAssertNotNil(inside?.1, frame.rawValue)
        }

        // A doctrine row of 'fill' turns it off in the slot.
        var filled: (Bool, Color?)?
        host(Probe { filled = ($0, $1) }.cardArt(.fill, stock: CardInk.night))
        XCTAssertEqual(filled?.0, false)
    }

    private struct OpeningProbe: View {
        @Environment(\.nukePhotoInset) private var inset
        let read: (EdgeInsets) -> Void
        var body: some View { Color.clear.onAppear { read(inset) } }
    }

    func testFrameDecorationsLeaveThePhotoCornersClear() throws {
        let car = TradingCardFixtures.print(TradingCardFixtures.cars[0])
        // Full-size Battle has a gem and a slanted foot. The compact
        // grid cell uses a rectangular opening without either decoration.
        let full = CGSize(width: 378, height: 528)
        let unit = CardImprintLayout(size: full).faceWidth / 63
        var opening: EdgeInsets?
        host(TradingCard(frame: .tech, print: car) { OpeningProbe { opening = $0 } }, size: full)
        let tech = try XCTUnwrap(opening)
        XCTAssertGreaterThan(tech.top, unit * 11.2, "HP hex")
        XCTAssertGreaterThanOrEqual(tech.leading, unit * 2.9, "bevel")
        XCTAssertEqual(tech.leading, tech.trailing)
        opening = nil
        host(TradingCard(frame: .battle, print: car) { OpeningProbe { opening = $0 } }, size: full)
        let battle = try XCTUnwrap(opening)
        XCTAssertGreaterThan(battle.top, unit * 1.4, "gem")
        XCTAssertGreaterThan(battle.leading, unit * 0.8, "rotated state tab")
        XCTAssertGreaterThan(battle.bottom, unit * 4.5, "slanted foot and keyline")
        opening = nil
        host(TradingCard(frame: .battle, print: car) { OpeningProbe { opening = $0 } })
        XCTAssertEqual(try XCTUnwrap(opening), EdgeInsets(), "no phantom tab in compact cells")
    }

    /// A test photo with a ruled edge and a mark in each corner: when it is drawn whole, all four show.
    private func photo(_ w: CGFloat, _ h: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { c in
            UIColor(white: 0.55, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            UIColor.systemTeal.setFill(); c.cgContext.fillEllipse(in: CGRect(x: w * 0.1, y: h * 0.3, width: w * 0.8, height: h * 0.4))
            UIColor.magenta.setStroke(); c.cgContext.setLineWidth(min(w, h) * 0.04)
            c.cgContext.stroke(CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: min(w, h) * 0.02, dy: min(w, h) * 0.02))
            UIColor.yellow.setFill()
            let m = min(w, h) * 0.1
            for (x, y) in [(0, 0), (w - m, 0), (0, h - m), (w - m, h - m)] { c.fill(CGRect(x: x, y: y, width: m, height: m)) }
        }
    }

    /// Renders every frame with a wide photo and an upright one to CARD_RENDER_DIR, to look at; skipped without it.
    func testRenderEveryFrameWithAWideAndAnUprightPhoto() async throws {
        guard let out = ProcessInfo.processInfo.environment["CARD_RENDER_DIR"] else { throw XCTSkip("CARD_RENDER_DIR unset") }
        let car = TradingCardFixtures.cars[0]
        for (name, size) in [("wide", CGSize(width: 1600, height: 900)), ("upright", CGSize(width: 900, height: 1200))] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("card-art-fit-\(name).png")
            try XCTUnwrap(photo(size.width, size.height).pngData()).write(to: file)
            _ = await RemoteImageCache.shared.image(file, maxPixel: 1200)
            XCTAssertNotNil(RemoteImageCache.shared.cached(file, maxPixel: 1200))
            for frame in TradingCardFrame.allCases {
                let view = TradingCard(frame: frame, print: TradingCardFixtures.print(car)) { NukePhoto(url: file, maxPixel: 1200) }
                    .frame(width: 380, height: 380 * 88 / 63)
                let r = ImageRenderer(content: view.environmentObject(session))
                r.scale = 2
                let data = try XCTUnwrap(r.uiImage?.pngData())
                try data.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(frame.rawValue)-\(name).png"))
            }
        }
    }
}
