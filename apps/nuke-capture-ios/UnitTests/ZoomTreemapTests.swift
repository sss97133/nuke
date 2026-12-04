import XCTest
@testable import NukeCapture

/// The rolled-out market (ZoomTreemap.swift): zoom never moves a cell relative to the point being pinched, the
/// canvas always covers the screen at rest, the layout is fixed under zoom, and a tap goes one step deeper.
final class ZoomTreemapTests: XCTestCase {
    private let screen = CGSize(width: 390, height: 722)

    /// Synthetic groups (fixture names, not market data): makes of falling value, each with falling families.
    private func groups(_ makes: Int = 24, families: Int = 14) -> [TreemapDatum] {
        (0..<makes).map { m in
            let kids = (0..<families).map { f in
                TreemapDatum(id: "f:M\(m)|F\(f)", label: "Family \(m).\(f)", value: Double(1000 - f * 60) * Double(makes - m))
            }
            return TreemapDatum(id: "b:M\(m)", label: "Make \(m)", value: kids.reduce(0) { $0 + $1.value },
                                children: kids, wordmark: "Make \(m)")
        }
    }

    func testZoomKeepsThePointUnderThePinch() {
        let start = ZoomViewport(scale: 1.7, offset: CGSize(width: -120, height: -300))
        for p in [CGPoint(x: 10, y: 20), CGPoint(x: 195, y: 361), CGPoint(x: 380, y: 700)] {
            for m in [0.4, 1.0, 2.5, 7.0] as [CGFloat] {
                let before = start.reference(p), after = start.zoomed(by: m, about: p).reference(p)
                XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
                XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
            }
        }
    }

    func testRestingViewportCoversTheScreen() {
        let canvas = CGSize(width: 390, height: 722 * 1.6)
        let wild = [ZoomViewport(scale: 0.3, offset: CGSize(width: 400, height: 900)),
                    ZoomViewport(scale: 3, offset: CGSize(width: 500, height: -9000)),
                    ZoomViewport(scale: 99, offset: .zero)]
        for v in wild {
            let c = v.clamped(canvas: canvas, viewport: screen, maxScale: 8)
            XCTAssertGreaterThanOrEqual(c.scale, 1); XCTAssertLessThanOrEqual(c.scale, 8)
            let shown = c.screen(CGRect(origin: .zero, size: canvas))
            XCTAssertLessThanOrEqual(shown.minX, 0.001); XCTAssertGreaterThanOrEqual(shown.maxX, screen.width - 0.001)
            XCTAssertLessThanOrEqual(shown.minY, 0.001); XCTAssertGreaterThanOrEqual(shown.maxY, screen.height - 0.001)
        }
    }

    func testFittingShowsTheCellWhole() {
        let r = CGRect(x: 200, y: 120, width: 90, height: 60)
        let v = ZoomViewport.fitting(r, viewport: screen)
        let s = v.screen(r)
        XCTAssertGreaterThanOrEqual(s.minX, 0); XCTAssertLessThanOrEqual(s.maxX, screen.width)
        XCTAssertGreaterThanOrEqual(s.minY, 0); XCTAssertLessThanOrEqual(s.maxY, screen.height)
        XCTAssertEqual(s.midX, screen.width / 2, accuracy: 0.5)
    }

    func testChildrenSitInsideTheirParentBelowItsHeader() {
        let m = ZoomTreemapModel.build(groups(), canvas: screen, viewport: screen)
        XCTAssertFalse(m.roots.isEmpty)
        for n in m.nodes {
            XCTAssertTrue(n.rect.width > 0 && n.rect.height > 0 && n.rect.minX.isFinite)
            for c in n.children {
                let r = m.nodes[c].rect
                XCTAssertTrue(n.rect.insetBy(dx: -0.01, dy: -0.01).contains(r), "\(m.nodes[c].datum.id) escapes \(n.datum.id)")
                XCTAssertGreaterThanOrEqual(r.minY, n.rect.minY + n.band - 0.01)
            }
        }
        // Every root fits the canvas.
        for i in m.roots {
            XCTAssertTrue(CGRect(origin: .zero, size: screen).insetBy(dx: -0.01, dy: -0.01).contains(m.nodes[i].rect))
        }
        XCTAssertGreaterThanOrEqual(m.maxScale, 4)
    }

    func testRollingOutMakesTheCanvasTaller() {
        let tall = ZoomTreemapModel.build(groups(), canvas: CGSize(width: 390, height: 722 * 1.6), viewport: screen)
        XCTAssertEqual(tall.canvas.height, 722 * 1.6, accuracy: 0.001)
        let rest = ZoomViewport().clamped(canvas: tall.canvas, viewport: screen, maxScale: tall.maxScale)
        XCTAssertEqual(rest.scale, 1)
        // At rest the canvas runs past the bottom: there is somewhere to scroll.
        XCTAssertGreaterThan(rest.screen(CGRect(origin: .zero, size: tall.canvas)).maxY, screen.height + 100)
    }

    func testTapGoesOneStepDeeper() throws {
        let m = ZoomTreemapModel.build(groups(), canvas: screen, viewport: screen)
        let make = try XCTUnwrap(m.roots.first { m.nodes[$0].datum.id == "b:M0" })
        let family = try XCTUnwrap(m.nodes[make].children.first { m.nodes[$0].datum.kind == .item })
        let root = ZoomViewport()
        let p = root.screen(m.nodes[family].rect)
        // At the whole market, a tap on a family goes to its make first.
        XCTAssertEqual(m.tap(at: CGPoint(x: p.midX, y: p.midY), root, viewport: screen), .zoom(make))
        // Inside the make, the same family opens.
        let inMake = ZoomViewport.fitting(m.nodes[make].rect, viewport: screen)
        let q = inMake.screen(m.nodes[family].rect)
        XCTAssertEqual(m.focus(inMake, viewport: screen).first, make)
        XCTAssertEqual(m.tap(at: CGPoint(x: q.midX, y: q.midY), inMake, viewport: screen), .open(family))
        // The make's header, once you are in it, opens the make.
        let h = inMake.screen(m.nodes[make].rect)
        XCTAssertEqual(m.tap(at: CGPoint(x: h.midX, y: h.minY + m.nodes[make].band * inMake.scale / 2), inMake, viewport: screen), .open(make))
    }

    /// A wide make fitted by its width covers a third of a tall screen; it is still where you are, so a tap on one of
    /// its families opens the family instead of re-fitting the make forever. And the same for tall cells in landscape.
    func testWideAndTallCellsBecomeWhereYouAre() throws {
        for screen in [CGSize(width: 390, height: 722), CGSize(width: 738, height: 302)] {
            let m = ZoomTreemapModel.build(groups(9, families: 6), canvas: screen, viewport: screen)
            for make in m.roots where !m.nodes[make].children.isEmpty {
                let v = ZoomViewport.fitting(m.nodes[make].rect, viewport: screen)
                XCTAssertEqual(m.focus(v, viewport: screen).first, make, "\(m.nodes[make].datum.id) at \(screen)")
                guard let fam = m.nodes[make].children.first(where: { m.nodes[$0].children.isEmpty }) else { continue }
                let r = v.screen(m.nodes[fam].rect)
                guard min(r.width, r.height) >= 36 else { continue }
                XCTAssertEqual(m.tap(at: CGPoint(x: r.midX, y: r.midY), v, viewport: screen), .open(fam))
            }
        }
    }

    func testRemainderHeaderOpensNothing() throws {
        var g = groups(3, families: 6)
        g.append(TreemapDatum(id: "rest", label: "Other makes", value: g[2].value * 0.9, children: groups(8, families: 2)
            .map { TreemapDatum(id: "b:R\($0.id)", label: $0.label, value: $0.value / 3) }, kind: .folded))
        let m = ZoomTreemapModel.build(g, canvas: screen, viewport: screen)
        let rest = try XCTUnwrap(m.index(of: "rest"))
        let v = ZoomViewport.fitting(m.nodes[rest].rect, viewport: screen)
        let h = v.screen(m.nodes[rest].rect)
        XCTAssertEqual(m.tap(at: CGPoint(x: h.midX, y: h.minY + m.nodes[rest].band * v.scale / 2), v, viewport: screen), .none)
    }

    func testFocusFollowsTheScreen() throws {
        let m = ZoomTreemapModel.build(groups(), canvas: screen, viewport: screen)
        XCTAssertTrue(m.focus(ZoomViewport(), viewport: screen).isEmpty, "the whole market has no single place")
        let make = try XCTUnwrap(m.roots.first)
        XCTAssertEqual(m.focus(.fitting(m.nodes[make].rect, viewport: screen), viewport: screen), [make])
    }
}
