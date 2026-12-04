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
}
