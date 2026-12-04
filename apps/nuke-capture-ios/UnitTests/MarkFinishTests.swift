import XCTest
import SwiftUI
@testable import NukeCapture

/// The make mark's print rule: a chrome mask that reads on every ground, never the brand's colour, and never a
/// wordmark newer than the car.
final class MarkFinishTests: XCTestCase {
    /// Ground luminances 0, 0.05 ... 1.
    private var grounds: [Double] { (0...20).map { Double($0) * 0.05 } }

    func testContrastIsTheWCAGRatio() {
        XCTAssertEqual(MarkFinishRule.contrast(1, 0), 21, accuracy: 0.001)
        XCTAssertEqual(MarkFinishRule.contrast(0, 1), 21, accuracy: 0.001)
        XCTAssertEqual(MarkFinishRule.contrast(0.4, 0.4), 1, accuracy: 0.001)
    }

    func testLightChromeReadsOnEveryGround() {
        for g in grounds {
            XCTAssertGreaterThanOrEqual(MarkFinish.lightChrome.legibility(onGround: g), MarkFinishRule.floor,
                                        "light chrome on ground \(g)")
        }
    }

    func testDarkChromeReadsOnEveryGround() {
        for g in grounds {
            XCTAssertGreaterThanOrEqual(MarkFinish.darkChrome.legibility(onGround: g), MarkFinishRule.floor,
                                        "dark chrome on ground \(g)")
        }
    }

    func testTheFinishPickedForALuminanceReadsThere() {
        for g in grounds {
            let finish = MarkFinishRule.finish(groundLuminance: g)
            XCTAssertGreaterThanOrEqual(finish.legibility(onGround: g), MarkFinishRule.floor, "picked finish on ground \(g)")
        }
        XCTAssertEqual(MarkFinishRule.finish(groundLuminance: 0), .lightChrome)
        XCTAssertEqual(MarkFinishRule.finish(groundLuminance: 1), .darkChrome)
    }

    /// With nothing said about the ground, and over a photograph, the mark is light chrome with its dark edge.
    func testTheDefaultAndPhotoFinishReadOnEveryGround() {
        for ground in [MarkGround.unknown, .photo] {
            let finish = MarkFinishRule.finish(for: ground)
            XCTAssertEqual(finish, .lightChrome)
            for g in grounds {
                XCTAssertGreaterThanOrEqual(finish.legibility(onGround: g), MarkFinishRule.floor, "\(ground) on ground \(g)")
            }
        }
        XCTAssertEqual(EnvironmentValues().markGround, .unknown)
    }

    func testNamedGroundsTakeTheOppositeTone() {
        XCTAssertEqual(MarkFinishRule.finish(for: .light), .darkChrome)
        XCTAssertEqual(MarkFinishRule.finish(for: .dark), .lightChrome)
        // A plain light surface (white) and a plain dark one (black): the body alone carries the mark.
        XCTAssertGreaterThanOrEqual(MarkFinish.darkChrome.bodyContrast(onGround: 1), 7)
        XCTAssertGreaterThanOrEqual(MarkFinish.lightChrome.bodyContrast(onGround: 0), 7)
    }

    /// The edge is the opposite tone of the body, so where one fades into the ground the other stands out.
    func testTheEdgeOpposesTheBody() {
        for finish in [MarkFinish.lightChrome, .darkChrome] {
            for band in finish.bands {
                XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(band, finish.edge), 7, "\(finish.tone) band \(band)")
            }
        }
    }

    func testTheReflectionStaysInsideTheMark() {
        for x in stride(from: -1.4, through: 1.4, by: 0.2) {
            for y in stride(from: -1.4, through: 1.4, by: 0.2) {
                let light = CGPoint(x: x, y: y)
                let h = MarkFinishRule.horizon(light: light)
                XCTAssertTrue((0.28...0.72).contains(h))
                let stops = MarkFinishRule.stops(.lightChrome, horizon: h).map(\.at)
                XCTAssertEqual(stops, stops.sorted(), "chrome stops out of order at \(light)")
                XCTAssertTrue(stops.allSatisfy { (0...1).contains($0) })
                let streak = MarkChrome.highlight(.darkChrome, light: light).map(\.location)
                XCTAssertEqual(streak, streak.sorted())
                XCTAssertTrue(streak.allSatisfy { (0...1).contains($0) })
            }
        }
        // Tilting the phone moves both the horizon and the highlight.
        XCTAssertNotEqual(MarkFinishRule.horizon(light: CGPoint(x: 0, y: -0.5)), MarkFinishRule.horizon(light: CGPoint(x: 0, y: 0.5)))
        XCTAssertNotEqual(MarkFinishRule.highlightCentre(light: CGPoint(x: -0.5, y: 0)),
                          MarkFinishRule.highlightCentre(light: CGPoint(x: 0.5, y: 0)))
    }

    func testOnlyLargeMarksMoveAndNeverUnderReduceMotion() {
        XCTAssertTrue(MarkFinishRule.follows(height: 22, reduceMotion: false, held: false))
        XCTAssertFalse(MarkFinishRule.follows(height: 22, reduceMotion: true, held: false))
        XCTAssertFalse(MarkFinishRule.follows(height: 22, reduceMotion: false, held: true))
        XCTAssertFalse(MarkFinishRule.follows(height: 14, reduceMotion: false, held: false))
    }

    // MARK: No brand colour

    func testNoCatalogueEntryCanPrintInItsOwnColours() throws {
        let entries = MakeWordmarkCatalogue.allEntries
        XCTAssertFalse(entries.isEmpty, "the bundled catalogue did not load")
        XCTAssertTrue(entries.contains { $0.rendering == "original" }, "the catalogue still marks some wordmarks 'original'")
        for entry in entries {
            XCTAssertEqual(MakeIdentityView.renderingMode(for: entry), .template, "\(entry.key) can print in brand colour")
        }
        // And the view's source names no other way to draw an asset.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for file in ["MakeIdentityView.swift", "MarkFinish.swift"] {
            let src = try String(contentsOf: root.appendingPathComponent("Sources/NukeCapture/\(file)"), encoding: .utf8)
            XCTAssertFalse(src.contains(".original"), "\(file) can reach original rendering")
            XCTAssertFalse(src.contains(".shadow("), "\(file) draws a shadow; the edge is a stroke of the mask")
        }
    }

    // MARK: Era

    func testAWordmarkAppliesOnlyFromItsCitedYear() {
        XCTAssertFalse(MakeWordmarkCatalogue.applies(firstYear: nil, to: 2026))
        XCTAssertFalse(MakeWordmarkCatalogue.applies(firstYear: 2000, to: 1999))
        XCTAssertTrue(MakeWordmarkCatalogue.applies(firstYear: 2000, to: 2000))
        XCTAssertTrue(MakeWordmarkCatalogue.applies(firstYear: 2000, to: 2026))
    }

    func testA1965ChevroletGetsNoBundledWordmark() {
        XCTAssertNotNil(MakeWordmarkCatalogue.entry(for: "Chevrolet"), "the picker's undated lookup keeps the mark")
        XCTAssertNil(MakeWordmarkCatalogue.entry(for: "Chevrolet", year: 1965))
    }

    func testEveryCitedEraHasItsPageAndAppliesToday() throws {
        var cited = 0
        for entry in MakeWordmarkCatalogue.allEntries {
            guard let era = MakeWordmarkCatalogue.era(for: entry.key), let first = era.firstYear else {
                // No cited year: never printed on a dated car, whatever its year.
                for year in [1900, 1965, 2026] {
                    XCTAssertNil(MakeWordmarkCatalogue.entry(for: entry.key, year: year), "\(entry.key) has no cited year")
                }
                continue
            }
            cited += 1
            let source = try XCTUnwrap(era.source, "\(entry.key) states a year with no page")
            XCTAssertTrue(source.hasPrefix("https://"), "\(entry.key) cites \(source)")
            XCTAssertTrue((1886...2026).contains(first), "\(entry.key) first year \(first)")
            XCTAssertNotNil(MakeWordmarkCatalogue.entry(for: entry.key, year: 2026), "\(entry.key) applies to a current car")
            XCTAssertNil(MakeWordmarkCatalogue.entry(for: entry.key, year: first - 1), "\(entry.key) printed before its year")
        }
        XCTAssertGreaterThan(cited, 0, "no bundled wordmark has a cited year")
    }

    // MARK: Minimum size

    /// Every (height, maxWidth) the app draws a make mark at, 2026-12-04. Sizes that follow a layout are listed at
    /// both ends of their range; card sizes are in card units (card width / 63) at three card widths.
    static let drawnSizes: [(site: String, height: CGFloat, maxWidth: CGFloat)] = {
        var sizes: [(String, CGFloat, CGFloat)] = [
            ("vehicle hero title and chip", 22, 150),
            ("filter bar chip", 14, 90),
            ("filter make picker", 16, 100),
            ("vehicle row, feed/board/record", 20, 140),
            ("vehicle row, other", 16, 140),
            ("vehicle row, search result", 16, 96),
            ("ledger map brand row", 18, 140),
            ("glass treemap header, narrow", 13, 40),
            ("glass treemap header, narrowest tile that shows one", 13, 55),
            ("glass treemap header, wide", 18, 300),
            ("glass treemap tile, smallest", 12, 30),
            ("glass treemap tile, narrowest tile that shows one", 12, 82),
            ("glass treemap tile, big", 18, 120),
            ("glass treemap tile, huge", 26, 300),
            ("glass treemap drill title", 22, 220),
            ("zoom treemap band, smallest", 12, 40),
            ("zoom treemap band, largest", 26, 200),
        ]
        for u: CGFloat in [2, 3, 6] {
            sizes.append(("card make zone a, u=\(u)", 2.6 * u, 14 * u))
            sizes.append(("card make zone b, u=\(u)", 3 * u, 15 * u))
            sizes.append(("card make zone c, u=\(u)", 3.2 * u, 12 * u))
        }
        return sizes.map { (site: $0.0, height: $0.1, maxWidth: $0.2) }
    }()

    private func label(_ entry: MakeWordmarkCatalogue.Entry) -> String { entry.brand ?? entry.key }

    func testMeasureFindsTheThinStroke() throws {
        // A 6 px bar (240 px of ink) and a 2 px bar (80 px): a quarter of the ink is 2 px wide.
        let w = 40, h = 20
        var ink = [Bool](repeating: false, count: w * h)
        for y in 2..<8 { for x in 0..<w { ink[y * w + x] = true } }
        XCTAssertEqual(try XCTUnwrap(MarkGeometry.measure(ink: ink, width: w, height: h)).thinStroke, 0.3, accuracy: 0.0001)
        for y in 12..<14 { for x in 0..<w { ink[y * w + x] = true } }
        XCTAssertEqual(try XCTUnwrap(MarkGeometry.measure(ink: ink, width: w, height: h)).thinStroke, 0.1, accuracy: 0.0001)
        XCTAssertNil(MarkGeometry.measure(ink: [Bool](repeating: false, count: w * h), width: w, height: h))
    }

    func testStoredGeometryIsTheMasksOwn() throws {
        let entries = MakeWordmarkCatalogue.allEntries
        XCTAssertEqual(entries.count, 34)
        let pixel = 1.0 / Double(MarkGeometry.measuredHeight)
        for entry in entries {
            let image = try XCTUnwrap(UIImage(named: entry.asset), "\(entry.key) has no asset")
            let measured = try XCTUnwrap(MarkGeometry.measure(image: image), "\(entry.key) has no ink")
            let stored = try XCTUnwrap(MarkGeometry.stored[entry.key], "\(entry.key) has no stored stroke")
            XCTAssertEqual(stored, measured.thinStroke, accuracy: pixel + 0.0001, "\(entry.key): re-measure its mask")
        }
    }

    func testTheBoldFaceKeepsItsThinStroke() throws {
        let font = UIFont.systemFont(ofSize: 96, weight: .bold)
        for entry in MakeWordmarkCatalogue.allEntries {
            let name = label(entry) as NSString
            let size = name.size(withAttributes: [.font: font])
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                name.draw(at: .zero, withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
            let thin = try XCTUnwrap(MarkGeometry.measure(image: image)).thinStroke * Double(size.height) / 96
            XCTAssertGreaterThanOrEqual(thin, MarkFinishRule.textThinStroke, "\(name) in bold has a thinner stroke")
        }
    }

    func testEveryMarkReadsAtEverySizeTheAppDrawsIt() throws {
        let grounds: [MarkGround] = [.light, .dark, .photo, .unknown]
        let luminances = [1.0, 0.2, 0.0]   // white, mid, black
        for entry in MakeWordmarkCatalogue.allEntries {
            let thin = try XCTUnwrap(MarkGeometry.stored[entry.key], "\(entry.key) has no stored stroke")
            let textWidth = MarkFinishRule.textWidth(label(entry))
            for size in Self.drawnSizes {
                for ground in grounds {
                    let at = "\(entry.key) at \(size.site) (\(size.height)/\(size.maxWidth)) on \(ground)"
                    // The minimum, restated: 0.75 pt; on an unnamed ground also 1.5 times the edge's reach.
                    func least(_ height: CGFloat) -> Double {
                        if ground == .light || ground == .dark { return 0.75 }
                        return max(0.75, 1.5 * Double(min(1.5, max(0.5, height / 22))))
                    }
                    let drawn = min(size.height, size.maxWidth / entry.aspectRatio)
                    let textSize = min(size.height * 0.9, size.maxWidth / textWidth)
                    let form = MarkFinishRule.form(thinStroke: thin, aspect: entry.aspectRatio, textWidth: textWidth,
                                                   height: size.height, maxWidth: size.maxWidth, ground: ground)
                    switch form {
                    case .vector(let height):
                        XCTAssertEqual(height, drawn, accuracy: 0.001, at)
                        XCTAssertGreaterThanOrEqual(thin * Double(height), least(height), "\(at): vector under the minimum")
                    case .chromeText(let points):
                        XCTAssertEqual(points, textSize, accuracy: 0.001, at)
                        XCTAssertLessThan(thin * Double(drawn), least(drawn), "\(at): the vector reads and was not drawn")
                        XCTAssertGreaterThanOrEqual(0.095 * Double(points), least(points), "\(at): chrome text under the minimum")
                        let set = (label(entry) as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: points, weight: .bold)])
                        XCTAssertLessThanOrEqual(set.width, size.maxWidth + 0.5, "\(at): the name is wider than its box")
                    case .plainText:
                        XCTAssertLessThan(thin * Double(drawn), least(drawn), "\(at): the vector reads and was not drawn")
                        XCTAssertLessThan(0.095 * Double(textSize), least(textSize), "\(at): chrome text reads and was not drawn")
                    }
                    guard form != .plainText else { continue }   // plain text takes the line's own style
                    let finish = MarkFinishRule.finish(for: ground)
                    for l in luminances {
                        XCTAssertGreaterThanOrEqual(finish.legibility(onGround: l), 3.0, "\(at), ground luminance \(l)")
                    }
                }
            }
        }
    }

    func testThinMarksStepDownAtTheHeroSize() throws {
        func form(_ key: String, _ ground: MarkGround = .unknown) throws -> MarkForm {
            let entry = try XCTUnwrap(MakeWordmarkCatalogue.entry(for: key))
            return MarkFinishRule.form(thinStroke: MarkGeometry.stored[entry.key], aspect: entry.aspectRatio,
                                       textWidth: MarkFinishRule.textWidth(label(entry)), height: 22, maxWidth: 150,
                                       ground: ground)
        }
        for key in ["land-rover", "rolls-royce", "mercedes-benz", "alfa-romeo", "aston-martin"] {
            guard case .chromeText = try form(key) else { return XCTFail("\(key) is not set as chrome text at 22/150") }
        }
        for key in ["ford", "toyota", "chevrolet", "maserati"] {
            guard case .vector = try form(key) else { return XCTFail("\(key) lost its vector at 22/150") }
        }
        // On a named ground the body carries the contrast, so only the finest marks step down.
        for key in ["land-rover", "rolls-royce"] {
            guard case .chromeText = try form(key, .light) else { return XCTFail("\(key) kept its vector on a light ground") }
        }
        for key in ["mercedes-benz", "alfa-romeo", "aston-martin"] {
            guard case .vector = try form(key, .dark) else { return XCTFail("\(key) lost its vector on a dark ground") }
        }
        // No measurement, no vector.
        XCTAssertEqual(MarkFinishRule.form(thinStroke: nil, aspect: 5, textWidth: 4, height: 22, maxWidth: 150, ground: .light),
                       .chromeText(size: 19.8))
    }
}
