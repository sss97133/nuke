// The vehicle's photo grid: square cells on whole pixels, one gap across and down, and the photo a pinch keeps.

import XCTest
@testable import NukeCapture

final class VehicleGalleryGridTests: XCTestCase {
    private let widths: [CGFloat] = [320, 375, 390, 393, 402, 414, 430, 440, 744, 1024]
    private let scales: [CGFloat] = [2, 3]

    func testCellsAreSquareOnWholePixelsWithOneGapAtEveryDensity() {
        let gap = VehicleGalleryGeometry.gap
        for width in widths { for scale in scales { for columns in VehicleGalleryDensity.steps {
            let side = VehicleGalleryGeometry.cellSide(width: width, columns: columns, scale: scale)
            let inset = VehicleGalleryGeometry.inset(width: width, columns: columns, scale: scale)
            let where_ = "width \(width) @\(scale)x, \(columns) columns"
            XCTAssertEqual((side * scale).rounded(), side * scale, accuracy: 0.0001, "whole pixels: \(where_)")
            XCTAssertEqual((inset * scale).rounded(), inset * scale, accuracy: 0.0001, "whole pixels: \(where_)")

            let frames = (0..<(columns * 3)).map { VehicleGalleryGeometry.frame(of: $0, width: width, columns: columns, scale: scale) }
            for (i, f) in frames.enumerated() {
                XCTAssertEqual(f.width, f.height, accuracy: 0.0001, "square: \(where_)")
                XCTAssertEqual(f.width, side, accuracy: 0.0001)
                if i % columns > 0 {
                    XCTAssertEqual(f.minX - frames[i - 1].maxX, gap, accuracy: 0.0001, "gap across: \(where_)")
                    XCTAssertEqual(f.minY, frames[i - 1].minY, accuracy: 0.0001, "no ragged row: \(where_)")
                }
                if i >= columns {
                    XCTAssertEqual(f.minY - frames[i - columns].maxY, gap, accuracy: 0.0001, "gap down: \(where_)")
                    XCTAssertEqual(f.minX, frames[i - columns].minX, accuracy: 0.0001)
                }
            }
            // Edge to edge: what whole pixels leave over is under one pixel per column, split to the two edges.
            let trailing = width - frames[columns - 1].maxX
            XCTAssertGreaterThanOrEqual(trailing, inset - 0.0001, where_)
            XCTAssertLessThan(inset + trailing, CGFloat(columns) / scale + 0.0001, where_)
        } } }
    }

    func testRowsHoldEveryPhotoOnceAndOnlyTheLastIsShort() {
        for columns in VehicleGalleryDensity.steps {
            for count in [0, 1, 5, 60, 172] {
                let rows = VehicleGalleryGeometry.rows(count: count, columns: columns)
                XCTAssertEqual(rows.flatMap { Array($0) }, Array(0..<count))
                XCTAssertTrue(rows.dropLast().allSatisfy { $0.count == columns })
                XCTAssertEqual(rows.count, (count + columns - 1) / columns)
            }
        }
    }

    func testThePinchKeepsThePhotoUnderTheFingers() {
        let (width, scale, count): (CGFloat, CGFloat, Int) = (402, 3, 172)
        for columns in VehicleGalleryDensity.steps {
            for index in [0, 1, columns, 50, 171] {
                let frame = VehicleGalleryGeometry.frame(of: index, width: width, columns: columns, scale: scale)
                let middle = CGPoint(x: frame.midX, y: frame.midY)
                XCTAssertEqual(VehicleGalleryGeometry.index(at: middle, width: width, columns: columns, scale: scale, count: count), index)
            }
        }
        // A point in a gap, past the last photo, or outside the grid takes the nearest photo.
        XCTAssertEqual(VehicleGalleryGeometry.index(at: CGPoint(x: -20, y: -40), width: width, columns: 3, scale: scale, count: count), 0)
        XCTAssertEqual(VehicleGalleryGeometry.index(at: CGPoint(x: 400, y: 99_999), width: width, columns: 3, scale: scale, count: count), 171)
        XCTAssertEqual(VehicleGalleryGeometry.index(at: CGPoint(x: 9_999, y: 10), width: width, columns: 3, scale: scale, count: count), 2)
        XCTAssertNil(VehicleGalleryGeometry.index(at: .zero, width: width, columns: 3, scale: scale, count: 0))

        // After the density changes, the scroll view is sent to the row that now holds that photo.
        let ids = (0..<count).map { _ in UUID() }
        for (columns, first) in [(2, 50), (3, 48), (4, 48), (6, 48)] {
            XCTAssertEqual(VehicleGalleryGeometry.scrollTarget(index: 50, ids: ids, columns: columns),
                           VehicleGalleryGeometry.rowID(ids[first]), "\(columns) columns")
        }
        XCTAssertNil(VehicleGalleryGeometry.scrollTarget(index: count, ids: ids, columns: 3))

        // The row under the fingers is read from the rows as laid out, else the nearest built row.
        let place = VehicleGalleryPlace()
        place.rowMinY = ["a": 100, "b": 236, "c": 372]
        XCTAssertEqual(place.row(at: 300, pitch: 136)?.id, "b")
        XCTAssertEqual(place.row(at: -50, pitch: 136)?.id, "a")
        XCTAssertEqual(place.row(at: 900, pitch: 136)?.id, "c")
        XCTAssertNil(VehicleGalleryPlace().row(at: 10, pitch: 136))
    }

    func testAShortLandingIsCorrectedFromWhereItLanded() {
        // A scroll view whose viewport starts 62 pt down and is 778 pt high: a row sent to fraction f lands with
        // its top at 62 + f * (778 - height). The first send assumes neither number.
        func scrollView(_ f: CGFloat, height: CGFloat) -> CGFloat { 62 + f * (778 - height) }
        var landing = VehicleGalleryLanding(wanted: 401, rowHeight: 99, viewportHeight: 874)
        var fraction = landing.first
        var at = scrollView(fraction, height: 99)
        XCTAssertFalse(landing.landed(at))
        for _ in 0..<3 {
            guard let next = landing.next(after: fraction, landed: at) else { break }
            fraction = next
            at = scrollView(fraction, height: 99)
        }
        XCTAssertEqual(at, 401, accuracy: 1)
        XCTAssertNil(landing.next(after: fraction, landed: at), "landed: nothing more to send")

        // At the end of the content the scroll view stops answering; the correction stops too.
        var stuck = VehicleGalleryLanding(wanted: 401, rowHeight: 99, viewportHeight: 874)
        let first = stuck.first
        let second = stuck.next(after: first, landed: 520)
        XCTAssertNotNil(second)
        XCTAssertNil(stuck.next(after: second ?? 0, landed: 520))
    }

    func testTheHeaderReadsTheCountOnly() {
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 60, total: 172, reachedEnd: false), "60 of 172")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 172, total: 172, reachedEnd: true), "172 photos")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 1, total: 1, reachedEnd: true), "1 photo")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 60, total: nil, reachedEnd: false), "60 loaded")
        XCTAssertEqual(VehicleGalleryGeometry.countLine(loaded: 60, total: nil, reachedEnd: true), "60 photos")
        for line in [VehicleGalleryGeometry.countLine(loaded: 60, total: 172, reachedEnd: false),
                     VehicleGalleryGeometry.countLine(loaded: 120, total: 172, reachedEnd: true)] {
            XCTAssertFalse(line.contains("more pages") || line.contains("eligible"), line)
        }
    }
}
