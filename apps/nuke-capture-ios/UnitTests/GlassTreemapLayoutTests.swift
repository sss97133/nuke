import XCTest
@testable import NukeCapture

/// The one treemap's layout: every rect inside the bounds, no two overlapping, every area proportional to its
/// value, the bounds fully used; folding and reconciling never lose or invent value.
final class GlassTreemapLayoutTests: XCTestCase {
    private let sizes = [CGSize(width: 382, height: 640),   // iPhone 18 Pro canvas under the Explore chrome
                         CGSize(width: 446, height: 560),   // iPhone Duo outer screen
                         CGSize(width: 649, height: 820),   // iPhone Duo inner screen
                         CGSize(width: 120, height: 90)]

    private func check(_ values: [Double], file: StaticString = #filePath, line: UInt = #line) {
        for size in sizes {
            let bounds = CGRect(origin: .zero, size: size)
            let cells = TreemapLayout.squarify(values.enumerated().map { (item: $0.offset, area: $0.element) }, in: bounds)
            let positive = values.filter { $0 > 0 }
            XCTAssertEqual(cells.count, positive.count, "one rect per positive value", file: file, line: line)
            let total = positive.reduce(0, +)
            var covered = 0.0
            for c in cells {
                XCTAssertGreaterThanOrEqual(c.rect.minX, -0.001, file: file, line: line)
                XCTAssertGreaterThanOrEqual(c.rect.minY, -0.001, file: file, line: line)
                XCTAssertLessThanOrEqual(c.rect.maxX, size.width + 0.001, file: file, line: line)
                XCTAssertLessThanOrEqual(c.rect.maxY, size.height + 0.001, file: file, line: line)
                let area = Double(c.rect.width * c.rect.height)
                let want = values[c.item] / total * Double(size.width * size.height)
                XCTAssertEqual(area, want, accuracy: max(0.5, want * 0.001), "area ∝ value", file: file, line: line)
                covered += area
            }
            XCTAssertEqual(covered, Double(size.width * size.height), accuracy: 1, "bounds fully used", file: file, line: line)
            for i in cells.indices {
                for j in cells.indices where j > i {
                    let o = cells[i].rect.intersection(cells[j].rect)
                    XCTAssertTrue(o.isNull || o.width * o.height < 0.01, "cells \(i) and \(j) overlap", file: file, line: line)
                }
            }
        }
    }

    func testSingleItemFillsTheBounds() { check([42]) }
    func testEqualItems() { check(Array(repeating: 1, count: 24)) }
    func testExtremeSkewLikeTheMarket() {
        // Ferrari $3.49B down to a $12K make: the root of the confirmed-sales map has this shape.
        check([3_490_812_400, 3_295_623_182, 2_788_046_816, 2_043_680_091, 730_146_942, 43_988_999, 1_200_000, 12_500])
    }
    func testZeroAndNegativeValuesAreDropped() { check([10, 0, -3, 5]) }
    func testEmptyAndZeroBounds() {
        XCTAssertTrue(TreemapLayout.squarify([(item: 0, area: 1.0)], in: .zero).isEmpty)
        XCTAssertTrue(TreemapLayout.squarify([(item: Int, area: Double)](), in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }

    func testFoldKeepsEveryDollar() {
        let nodes = (1...60).map { TreemapDatum(id: "n\($0)", label: "n\($0)", value: Double(1_000_000 / ($0 * $0)), count: $0) }
        let folded = TreemapLayout.fold(nodes, area: 382 * 640, minCellArea: 64 * 44, noun: "more", id: "fold")
        XCTAssertLessThan(folded.count, nodes.count)
        XCTAssertEqual(folded.last?.kind, .folded)
        XCTAssertEqual(folded.reduce(0) { $0 + $1.value }, nodes.reduce(0) { $0 + $1.value }, accuracy: 0.001)
        XCTAssertEqual(folded.last?.children.count, nodes.count - folded.count + 1)
        XCTAssertEqual(folded.last?.count, folded.last?.children.reduce(0) { $0 + ($1.count ?? 0) })
    }

    func testFoldLeavesSmallSetsAlone() {
        let nodes = [100.0, 1, 1].enumerated().map { TreemapDatum(id: "\($0.offset)", label: "", value: $0.element) }
        XCTAssertEqual(TreemapLayout.fold(nodes, area: 100, minCellArea: 50, noun: "more", id: "f").count, 3)
    }

    func testReconcileAddsTheUnlistedPartOfTheParent() {
        // Porsche 911, 2026-12-03: the family row is $2,184,403,625 / 18,733 sold; the 200 listed models reach
        // $1,812,737,637 / 15,885.
        let kids = [TreemapDatum(id: "a", label: "a", value: 1_812_737_637, count: 15_885)]
        let out = TreemapLayout.reconcile(kids, parentValue: 2_184_403_625, parentCount: 18_733, label: "Beyond", id: "u")
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[1].kind, .unitemized)
        XCTAssertFalse(out[1].opens)
        XCTAssertEqual(out[1].value, 371_665_988, accuracy: 0.5)
        XCTAssertEqual(out[1].count, 2_848)
        XCTAssertEqual(out.reduce(0) { $0 + $1.value }, 2_184_403_625, accuracy: 0.5)
    }

    func testReconcileIgnoresRoundingAndOvershoot() {
        let kids = [TreemapDatum(id: "a", label: "a", value: 999.5)]
        XCTAssertEqual(TreemapLayout.reconcile(kids, parentValue: 1000, parentCount: nil, label: "", id: "u").count, 1)
        XCTAssertEqual(TreemapLayout.reconcile(kids, parentValue: 900, parentCount: nil, label: "", id: "u").count, 1)
    }

    func testFoldAndLayLeavesNoSliverAndKeepsEveryDollar() {
        // 650 makes with a long tail, like the root of the confirmed-sales map.
        let nodes = (1...650).map { TreemapDatum(id: "m\($0)", label: "m\($0)", value: 3_500_000_000 / pow(Double($0), 1.3)) }
        for size in sizes where size.width > 200 {
            let laid = TreemapLayout.foldAndLay(nodes, in: CGRect(origin: .zero, size: size), minCellArea: 40 * 28,
                                                minSide: 16, noun: "more", id: "f")
            for c in laid where c.item.kind == .item {
                XCTAssertGreaterThanOrEqual(min(c.rect.width, c.rect.height), 16, "sliver \(c.item.id) at \(size)")
            }
            XCTAssertEqual(laid.reduce(0) { $0 + $1.item.value }, nodes.reduce(0) { $0 + $1.value }, accuracy: 1)
        }
    }

    func testShareAndStableHue() {
        XCTAssertEqual(TreemapLayout.share(258.5, of: 722.5), "36%")
        XCTAssertEqual(TreemapLayout.share(0.17, of: 72), "0.2%")
        XCTAssertEqual(TreemapLayout.share(1, of: 0), "—")
        XCTAssertEqual(TreemapLayout.hue(for: "Porsche"), TreemapLayout.hue(for: "PORSCHE"))
    }
}

final class GlassTreemapDrawableTests: XCTestCase {
    /// BMW at 107×72 pt: a 0.7% "No family recorded" remainder lays out 39×0.8 pt; inset by half a point it is
    /// CGRect.null, which must never be drawn (its infinite origin turned the whole group's layout to NaN).
    func testSubPointCellIsNotDrawable() {
        let thin = CGRect(x: 60, y: 67, width: 39, height: 0.8).insetBy(dx: 0.5, dy: 0.5)
        XCTAssertTrue(thin.isNull)
        XCTAssertFalse(GlassTreemapView.drawable(thin))
        XCTAssertFalse(GlassTreemapView.drawable(CGRect(x: 0, y: 0, width: 39, height: 1.5)))
        XCTAssertTrue(GlassTreemapView.drawable(CGRect(x: 4, y: 22, width: 16, height: 46)))
    }

    /// Remainders (a reader's "rest" row, a fold) are laid last, so the top-left slot is always a real cell.
    func testRemaindersAreLaidLast() {
        let kids = [
            TreemapDatum(id: "more", label: "+124 smaller families", value: 285, kind: .unitemized, opens: false),
            TreemapDatum(id: "m3", label: "M3", value: 124),
            TreemapDatum(id: "z8", label: "Z8", value: 54),
            TreemapDatum(id: "m5", label: "M5", value: 50),
            TreemapDatum(id: "507", label: "507", value: 37),
            TreemapDatum(id: "other", label: "No family recorded", value: 5, kind: .unitemized, opens: false),
        ]
        let laid = TreemapLayout.foldAndLay(kids, in: CGRect(x: 0, y: 0, width: 300, height: 200),
                                            minCellArea: 10, minSide: 4, noun: "more", id: "f")
        XCTAssertEqual(laid.first?.item.id, "m3")
        XCTAssertEqual(laid.suffix(2).map(\.item.id), ["more", "other"])
    }
}

final class GlassTreemapRootFormTests: XCTestCase {
    private let view = GlassTreemapView(nodes: [], scope: TreemapDatum(id: "market", label: "Market", value: 1), root: true)

    /// "Other makes": 590 makes, none big enough to read in a 120×100 cell, is one tile, never a box holding one
    /// "+590 more" box (Skylar's screenshot, 2026-12-03).
    func testRemainderOfTinyMakesIsATile() {
        let kids = (0..<590).map { TreemapDatum(id: "m\($0)", label: "Make \($0)", value: 1) }
        let rest = TreemapDatum(id: "rest", label: "Other makes", value: 590, children: kids, kind: .folded)
        XCTAssertEqual(view.rootForm(rest, CGRect(x: 0, y: 0, width: 120, height: 100), wide: false), .tile)
    }

    func testRemainderWithReadableMakesIsABucketAndAMakeIsAGroup() {
        let kids = [40.0, 30, 20, 10, 5].enumerated().map { TreemapDatum(id: "m\($0.offset)", label: "M\($0.offset)", value: $0.element) }
        let fold = TreemapDatum(id: "fold", label: "+5 more", value: 105, children: kids, kind: .folded)
        XCTAssertEqual(view.rootForm(fold, CGRect(x: 0, y: 0, width: 300, height: 240), wide: false), .bucket)
        let make = TreemapDatum(id: "b:BMW", label: "BMW", value: 105, children: kids)
        XCTAssertEqual(view.rootForm(make, CGRect(x: 0, y: 0, width: 107, height: 72), wide: false), .group)
        XCTAssertEqual(view.rootForm(make, CGRect(x: 0, y: 0, width: 60, height: 72), wide: false), .tile)
    }
}
