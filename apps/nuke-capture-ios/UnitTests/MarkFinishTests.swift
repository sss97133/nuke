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

    /// With nothing said about the ground, and over a photograph, the mark is the mirror inside its keyline.
    func testTheDefaultAndPhotoFinishReadOnEveryGround() {
        for ground in [MarkGround.unknown, .photo] {
            let finish = MarkFinishRule.finish(for: ground)
            XCTAssertEqual(finish, .chrome)
            for g in grounds {
                XCTAssertGreaterThanOrEqual(finish.legibility(onGround: g), MarkFinishRule.floor, "\(ground) on ground \(g)")
            }
        }
        XCTAssertEqual(EnvironmentValues().markGround, .unknown)
    }

    /// The mirror's body reads with the keyline and the bevel taken away: on white by its ground band (every stop of
    /// it, not only the horizon line), on black by its sky band.
    func testTheMirrorBodyReadsWithoutItsEdge() {
        let mirror = MarkFinish.chrome
        for stop in mirror.groundBand {
            XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(stop, 1), MarkFinishRule.floor, "ground stop \(stop) on white")
        }
        XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(mirror.horizon, 1), MarkFinishRule.floor)
        for stop in mirror.skyBand {
            XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(stop, 0), MarkFinishRule.floor, "sky stop \(stop) on black")
        }
        XCTAssertGreaterThanOrEqual(mirror.bandContrast(onGround: 1), MarkFinishRule.floor)
        XCTAssertGreaterThanOrEqual(mirror.bandContrast(onGround: 0), MarkFinishRule.floor)
        // The ground band is under the horizon, which rests a little below the middle and never leaves the mark.
        XCTAssertEqual(MarkFinishRule.horizon(light: .zero), 0.55, accuracy: 0.0001)
        // The specular edge is half an outline and is not what the every-ground rule counts.
        XCTAssertEqual(mirror.edgeContrast(onGround: 1), MarkFinishRule.contrast(mirror.edge, 1))
    }

    /// The bodies read with the keyline taken away, each on the ground it is chosen for. Light ground: every stop
    /// of the dark body, the horizon glint included, on white. Dark ground (the hero's scrim): every band of the
    /// light body on the scrim's darkest stop over a white photo; only the horizon line is dark there.
    func testEachBodyReadsOnItsOwnGroundWithoutItsEdge() {
        let onLight = MarkFinishRule.finish(for: .light)
        for stop in onLight.bands + [onLight.horizon] {
            XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(stop, 1), MarkFinishRule.floor, "light-ground stop \(stop) on white")
        }
        let scrim = MarkFinishRule.scrimGround(opacity: BuildStoryHero.scrimOpacity, photo: 1)
        XCTAssertEqual(scrim, 0.0732, accuracy: 0.0005)   // sRGB 0.3
        XCTAssertEqual(MarkFinishRule.scrimGround(opacity: 0, photo: 0.4), 0.4, accuracy: 0.0001)
        XCTAssertEqual(MarkFinishRule.scrimGround(opacity: 1, photo: 1), 0, accuracy: 0.0001)
        let onDark = MarkFinishRule.finish(for: .dark)
        for stop in onDark.bands {
            XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(stop, scrim), MarkFinishRule.floor, "dark-ground stop \(stop) on the scrim")
            XCTAssertGreaterThanOrEqual(MarkFinishRule.contrast(stop, 0), MarkFinishRule.floor, "dark-ground stop \(stop) on black")
        }
        // The ground band stays bright on a dark ground; the horizon line is the one dark stop.
        XCTAssertGreaterThan(onDark.groundBand.min() ?? 0, 0.5)
        XCTAssertLessThan(onDark.horizon, 0.2)
        XCTAssertLessThan(MarkFinish.chrome.groundBand.max() ?? 1, 0.3)
    }

    /// The horizon is a step: the sky's last stop and the horizon's first share a location, and so do the horizon's
    /// last and the ground's first. A mark of two lines gets a sky, a horizon and a ground in each.
    func testTheHorizonIsHardAndEachLineHasItsOwn() {
        let one = MarkFinishRule.stops(.chrome, horizon: 0.55)
        XCTAssertEqual(one.count, 6)
        XCTAssertEqual(one[1].at, one[2].at); XCTAssertEqual(one[3].at, one[4].at)
        XCTAssertEqual(one[3].at - one[2].at, MarkFinishRule.horizonLine, accuracy: 0.0001)
        XCTAssertEqual(one.map(\.ground), [false, false, false, false, true, true])
        let two = MarkFinishRule.stops(.chrome, horizon: 0.55, lines: [MarkLine(top: 0, bottom: 0.4), MarkLine(top: 0.6, bottom: 1)])
        XCTAssertEqual(two.count, 12)
        XCTAssertEqual(two.map(\.at), two.map(\.at).sorted())
        XCTAssertEqual(two[5].at, 0.4, accuracy: 0.0001); XCTAssertEqual(two[6].at, 0.6, accuracy: 0.0001)
        XCTAssertEqual(two[8].at, 0.6 + 0.4 * (0.55 - MarkFinishRule.horizonLine / 2), accuracy: 0.0001)
    }

    /// The ground band's warmth keeps the luminance the contrast rule is stated in.
    func testWarmthKeepsTheLuminance() {
        for l in MarkFinish.chrome.groundBand + [MarkFinish.chrome.horizon, 0.5] {
            let t = MarkFinishRule.tint(luminance: l, warmth: MarkFinish.chrome.warmth)
            XCTAssertEqual(0.2126 * t.r + 0.7152 * t.g + 0.0722 * t.b, l, accuracy: 0.0005)
            XCTAssertGreaterThan(t.r, t.g); XCTAssertGreaterThan(t.g, t.b)
        }
        let grey = MarkFinishRule.tint(luminance: 0.4, warmth: 0)
        XCTAssertEqual(grey.r, 0.4, accuracy: 0.0001); XCTAssertEqual(grey.b, 0.4, accuracy: 0.0001)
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

    /// The motion subscription follows eligibility in both directions while a mark stays on screen.
    func testTheMotionSubscriptionFollowsEligibility() {
        XCTAssertEqual(MarkFinishRule.motionChange(follows: true, attached: false), .attach)
        XCTAssertEqual(MarkFinishRule.motionChange(follows: false, attached: true), .detach)
        XCTAssertEqual(MarkFinishRule.motionChange(follows: true, attached: true), .none)
        XCTAssertEqual(MarkFinishRule.motionChange(follows: false, attached: false), .none)
        // A treemap zoom takes one mark across the moving height, both ways.
        var attached = false
        var log: [MarkFinishRule.MotionChange] = []
        for height: CGFloat in [12, 15.9, 16, 26, 16, 15.9, 12] {
            let follows = MarkFinishRule.follows(height: height, reduceMotion: false, held: false)
            let change = MarkFinishRule.motionChange(follows: follows, attached: attached)
            if change == .attach { attached = true }
            if change == .detach { attached = false }
            log.append(change)
        }
        XCTAssertEqual(log, [.none, .none, .attach, .none, .none, .detach, .none])
        XCTAssertFalse(attached)
        // Reduce Motion switched on under a large mark gives the sensor back; going away always does.
        XCTAssertEqual(MarkFinishRule.motionChange(follows: MarkFinishRule.follows(height: 22, reduceMotion: true, held: false),
                                                   attached: true), .detach)
        XCTAssertEqual(MarkFinishRule.motionChange(follows: false, attached: true), .detach)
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

    /// The name face's figures, restated: thin stroke, tight space and capital height per point of font size.
    static let nameStroke = 0.095, nameGap = 0.07, nameCap: CGFloat = 0.70

    func testMeasureFindsTheThinStrokeTheTightSpaceAndTheLines() throws {
        // A 6 px bar (240 px of ink): one line, no space bounded by ink.
        let w = 40, h = 20
        var ink = [Bool](repeating: false, count: w * h)
        for y in 2..<8 { for x in 0..<w { ink[y * w + x] = true } }
        let one = try XCTUnwrap(MarkGeometry.measure(ink: ink, width: w, height: h))
        XCTAssertEqual(one.thinStroke, 0.3, accuracy: 0.0001)
        XCTAssertNil(one.thinGap)
        XCTAssertEqual(one.lines, [])
        // Add a 2 px bar (80 px) four rows under it: a quarter of the ink is 2 px wide, the space between is 4 px,
        // and the mark has two lines.
        for y in 12..<14 { for x in 0..<w { ink[y * w + x] = true } }
        let two = try XCTUnwrap(MarkGeometry.measure(ink: ink, width: w, height: h))
        XCTAssertEqual(two.thinStroke, 0.1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(two.thinGap), 0.2, accuracy: 0.0001)
        XCTAssertEqual(two.lines, [MarkLine(top: 0.1, bottom: 0.4), MarkLine(top: 0.6, bottom: 0.7)])
        // A 3 px slot cut through the thick bar is the tight space now (30 px of 3-wide against 160 px of 4-wide).
        for y in 2..<8 { for x in 10..<13 { ink[y * w + x] = false } }
        // ... but only where ink bounds both ends: the slot is open to the top, closed across.
        XCTAssertEqual(try XCTUnwrap(MarkGeometry.measure(ink: ink, width: w, height: h)?.thinGap), 0.15, accuracy: 0.0001)
        XCTAssertNil(MarkGeometry.measure(ink: [Bool](repeating: false, count: w * h), width: w, height: h))
    }

    func testStoredGeometryIsTheMasksOwn() throws {
        let entries = MakeWordmarkCatalogue.allEntries
        XCTAssertEqual(entries.count, 34)
        XCTAssertEqual(MarkGeometry.stored.count, 34)
        let pixel = 1.0 / Double(MarkGeometry.measuredHeight) + 0.0001
        for entry in entries {
            let image = try XCTUnwrap(UIImage(named: entry.asset), "\(entry.key) has no asset")
            let measured = try XCTUnwrap(MarkGeometry.measure(image: image), "\(entry.key) has no ink")
            let stored = try XCTUnwrap(MarkGeometry.stored[entry.key], "\(entry.key) has no stored row")
            XCTAssertEqual(stored.thinStroke, measured.thinStroke, accuracy: pixel, "\(entry.key): re-measure its mask")
            XCTAssertEqual(stored.thinGap ?? -1, measured.thinGap ?? -1, accuracy: pixel, "\(entry.key): re-measure its spaces")
            XCTAssertEqual(stored.lines.count, measured.lines.count, "\(entry.key): re-measure its lines")
            for (a, b) in zip(stored.lines, measured.lines) {
                XCTAssertEqual(a.top, b.top, accuracy: pixel, entry.key); XCTAssertEqual(a.bottom, b.bottom, accuracy: pixel, entry.key)
            }
        }
        // The two-line lockups are the ones with lines.
        XCTAssertEqual(MarkGeometry.stored.filter { !$0.value.lines.isEmpty }.keys.sorted(), ["mitsubishi", "rolls-royce"])
    }

    /// The name face keeps the stroke, the space and the capital height the rule states for it.
    func testTheNameFaceKeepsItsFigures() throws {
        let font = MarkFinishRule.nameFont(size: 96)
        XCTAssertTrue(font.fontName.lowercased().contains("rounded"), font.fontName)
        XCTAssertEqual(font.capHeight / 96, MarkFinishRule.textCapHeight, accuracy: 0.02)
        for entry in MakeWordmarkCatalogue.allEntries {
            let name = label(entry) as NSString
            let size = name.size(withAttributes: [.font: font])
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                name.draw(at: .zero, withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
            let per = Double(size.height) / 96   // the measure is per image height; the rule is per font size
            let measured = try XCTUnwrap(MarkGeometry.measure(image: image))
            XCTAssertGreaterThanOrEqual(measured.thinStroke * per, MarkFinishRule.textThinStroke, "\(name): thinner stroke")
            XCTAssertGreaterThanOrEqual((measured.thinGap ?? 1) * per, MarkFinishRule.textThinGap, "\(name): tighter space")
        }
    }

    func testEveryMarkReadsAtEverySizeTheAppDrawsIt() throws {
        let grounds: [MarkGround] = [.light, .dark, .photo, .unknown]
        let luminances = [1.0, 0.2, 0.0]   // white, mid, black
        for entry in MakeWordmarkCatalogue.allEntries {
            let geometry = try XCTUnwrap(MarkGeometry.stored[entry.key], "\(entry.key) has no stored row")
            let thin = geometry.thinStroke, gap = geometry.thinGap ?? .infinity
            let textWidth = MarkFinishRule.textWidth(label(entry))
            for size in Self.drawnSizes {
                for ground in grounds {
                    let at = "\(entry.key) at \(size.site) (\(size.height)/\(size.maxWidth)) on \(ground)"
                    // The minimum, restated: 0.75 pt; on an unnamed ground also 1.5 times the keyline's reach.
                    func least(_ height: CGFloat) -> Double {
                        if ground == .light || ground == .dark { return 0.75 }
                        return max(0.75, 1.5 * Double(min(1.0, max(0.5, height / 30))))
                    }
                    let drawn = min(size.height, size.maxWidth / entry.aspectRatio)
                    let textSize = min(size.height * 0.9, size.maxWidth / textWidth)
                    let vectorReads = thin * Double(drawn) >= least(drawn) && gap * Double(drawn) >= least(drawn)
                    let nameReads = Self.nameStroke * Double(textSize) >= least(textSize * Self.nameCap)
                        && Self.nameGap * Double(textSize) >= least(textSize * Self.nameCap)
                    let form = MarkFinishRule.form(thinStroke: geometry.thinStroke, thinGap: geometry.thinGap,
                                                   aspect: entry.aspectRatio, textWidth: textWidth,
                                                   height: size.height, maxWidth: size.maxWidth, ground: ground)
                    switch form {
                    case .vector(let height):
                        XCTAssertEqual(height, drawn, accuracy: 0.001, at)
                        XCTAssertTrue(vectorReads, "\(at): vector under the minimum")
                    case .chromeText(let points):
                        XCTAssertEqual(points, textSize, accuracy: 0.001, at)
                        XCTAssertFalse(vectorReads, "\(at): the vector reads and was not drawn")
                        XCTAssertTrue(nameReads, "\(at): chrome name under the minimum")
                        let set = (label(entry) as NSString).size(withAttributes: [.font: MarkFinishRule.nameFont(size: points)])
                        XCTAssertLessThanOrEqual(set.width, size.maxWidth + 0.5, "\(at): the name is wider than its box")
                    case .plainText:
                        XCTAssertFalse(vectorReads, "\(at): the vector reads and was not drawn")
                        XCTAssertFalse(nameReads, "\(at): the chrome name reads and was not drawn")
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

    func testThinAndCrampedMarksStepDown() throws {
        func form(_ key: String, _ ground: MarkGround = .unknown, height: CGFloat = 22, maxWidth: CGFloat = 150) throws -> MarkForm {
            let entry = try XCTUnwrap(MakeWordmarkCatalogue.entry(for: key))
            let geometry = MarkGeometry.stored[entry.key]
            return MarkFinishRule.form(thinStroke: geometry?.thinStroke, thinGap: geometry?.thinGap,
                                       aspect: entry.aspectRatio, textWidth: MarkFinishRule.textWidth(label(entry)),
                                       height: height, maxWidth: maxWidth, ground: ground)
        }
        // The vehicle title's size, default ground: the hairline marks are set as chrome names.
        for key in ["land-rover", "rolls-royce", "mercedes-benz"] {
            guard case .chromeText = try form(key) else { return XCTFail("\(key) is not set as a chrome name at 22/150") }
        }
        for key in ["ford", "toyota", "chevrolet", "maserati", "alfa-romeo", "mitsubishi", "hummer"] {
            guard case .vector = try form(key) else { return XCTFail("\(key) lost its vector at 22/150") }
        }
        // The filter chip's size: Mitsubishi's and Hummer's letters close up (their strokes are heavy enough), and
        // both are set as names; two points taller and they are drawn again. Ford's script keeps its vector.
        for key in ["mitsubishi", "hummer"] {
            let geometry = try XCTUnwrap(MarkGeometry.stored[key])
            XCTAssertGreaterThanOrEqual(geometry.thinStroke * 14, 0.75, "\(key)'s strokes pass at 14 pt")
            XCTAssertLessThan(try XCTUnwrap(geometry.thinGap) * 14, 0.75, "\(key)'s spaces fail at 14 pt")
            for ground in [MarkGround.unknown, .light] {
                guard case .chromeText = try form(key, ground, height: 14, maxWidth: 90) else {
                    return XCTFail("\(key) kept a cramped vector at 14/90 on \(ground)")
                }
            }
            guard case .vector = try form(key, height: 16, maxWidth: 100) else { return XCTFail("\(key) lost its vector at 16/100") }
        }
        guard case .vector = try form("ford", height: 14, maxWidth: 90) else { return XCTFail("ford lost its vector at 14/90") }
        // On a named ground the same two hairline marks step down at the title's size.
        for key in ["land-rover", "rolls-royce"] {
            guard case .chromeText = try form(key, .light) else { return XCTFail("\(key) kept its vector on a light ground") }
        }
        // No measurement, no vector.
        XCTAssertEqual(MarkFinishRule.form(thinStroke: nil, thinGap: nil, aspect: 5, textWidth: 4, height: 22, maxWidth: 150, ground: .light),
                       .chromeText(size: 19.8))
        // A mark with no bounded space is held by its strokes alone.
        XCTAssertEqual(MarkFinishRule.form(thinStroke: 0.2, thinGap: nil, aspect: 5, textWidth: 4, height: 22, maxWidth: 150, ground: .unknown),
                       .vector(height: 22))
        XCTAssertEqual(MarkFinishRule.form(thinStroke: 0.2, thinGap: 0.02, aspect: 5, textWidth: 4, height: 22, maxWidth: 150, ground: .unknown),
                       .chromeText(size: 19.8))
    }
}
