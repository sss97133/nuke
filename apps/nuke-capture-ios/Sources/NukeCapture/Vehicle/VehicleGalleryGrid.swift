// VehicleGalleryGrid.swift — the geometry of the vehicle's photo grid (the Photos idiom).
//
// The owner, 2026-12-04: "make the whole image gallery responsive as nice as the photo app. it has ugly
// uneven spacing right now". The grid is square cells on whole pixels with one 2 pt gap across and down,
// edge to edge. Rows are direct children of the page's lazy stack, each with an id, so a change of density
// can scroll to the row that holds the photo under the fingers (the Browse grid's method).

import SwiftUI

enum VehicleGalleryGeometry {
    /// The one gap, across and down.
    static let gap: CGFloat = 2

    /// The square cell's side for a width and column count, on whole pixels, so every gap is the same.
    static func cellSide(width: CGFloat, columns: Int, scale: CGFloat) -> CGFloat {
        let n = CGFloat(max(columns, 1)), s = max(scale, 1)
        let pixels = ((width - gap * (n - 1)) * s / n).rounded(.down)
        return max(pixels, 1) / s
    }

    /// What whole-pixel cells leave over, split to the two edges (under one cell's worth of pixels in all).
    static func inset(width: CGFloat, columns: Int, scale: CGFloat) -> CGFloat {
        let n = CGFloat(max(columns, 1)), s = max(scale, 1)
        let slack = width - (cellSide(width: width, columns: columns, scale: scale) * n + gap * (n - 1))
        return max((slack / 2 * s).rounded(.down) / s, 0)
    }

    /// One photo's frame in the grid's own space.
    static func frame(of index: Int, width: CGFloat, columns: Int, scale: CGFloat) -> CGRect {
        let n = max(columns, 1)
        let side = cellSide(width: width, columns: columns, scale: scale)
        return CGRect(x: inset(width: width, columns: columns, scale: scale) + CGFloat(index % n) * (side + gap),
                      y: CGFloat(index / n) * (side + gap), width: side, height: side)
    }

    /// The photos of each row, in order; only the last row can be short.
    static func rows(count: Int, columns: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let n = max(columns, 1)
        return stride(from: 0, to: count, by: n).map { $0..<min($0 + n, count) }
    }

    static func rowID(_ first: UUID) -> String { "gallery-row:" + first.uuidString.lowercased() }

    /// The photo under a point in the grid's own space: the pinch's anchor. A point in a gap, beside a short
    /// last row or outside the grid takes the nearest photo.
    static func index(at point: CGPoint, width: CGFloat, columns: Int, scale: CGFloat, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let n = max(columns, 1)
        let pitch = cellSide(width: width, columns: columns, scale: scale) + gap
        let x = point.x - inset(width: width, columns: columns, scale: scale)
        let column = min(max(Int((x / pitch).rounded(.down)), 0), n - 1)
        let row = min(max(Int((point.y / pitch).rounded(.down)), 0), (count - 1) / n)
        return min(row * n + column, count - 1)
    }

    /// The row that holds a photo at a column count: what the scroll view is sent to after the density changes.
    static func scrollTarget(index: Int, ids: [UUID], columns: Int) -> String? {
        guard ids.indices.contains(index) else { return nil }
        return rowID(ids[index - index % max(columns, 1)])
    }

    /// The header's count: "60 of 172" while pages are still to come, "172 photos" when all are in.
    static func countLine(loaded: Int, total: Int?, reachedEnd: Bool) -> String {
        if let total, total > loaded { return "\(loaded.formatted()) of \(total.formatted())" }
        if reachedEnd || total != nil { return loaded == 1 ? "1 photo" : "\(loaded.formatted()) photos" }
        return "\(loaded.formatted()) loaded"
    }

    /// The render width asked for a cell: enough pixels for the cell at 3x, in two sizes so a step along the
    /// ladder changes the image only between three and four columns.
    static func thumbWidth(columns: Int) -> Int { columns <= 3 ? 600 : 300 }
}

/// Where the grid's rows are in the page's scroll view, as laid out. Kept out of view state: it changes on every
/// scroll frame and is read only when the density changes. A lazy stack places rows it has not built by
/// estimate, so where a row is can only be read from the row itself, never worked out from its number.
final class VehicleGalleryPlace {
    /// The photo section's top edge in the scroll view's space.
    var minY: CGFloat = 0
    var viewportHeight: CGFloat = 0
    /// The top edge of each row that is built, by row id, in the scroll view's space.
    var rowMinY: [String: CGFloat] = [:]

    /// The built row under a height of the scroll view's space, else the nearest built row.
    func row(at y: CGFloat, pitch: CGFloat) -> (id: String, minY: CGFloat)? {
        let hit = rowMinY.first { $0.value <= y && y < $0.value + pitch }
            ?? rowMinY.min { abs($0.value + pitch / 2 - y) < abs($1.value + pitch / 2 - y) }
        return hit.map { ($0.key, $0.value) }
    }
}

/// Sending a scroll view to a row "at this fraction of the viewport" lands where the scroll view's own idea of
/// its viewport puts it, and short when the rows between were placed by estimate. So the send is corrected from
/// what it did: each landing is read back, and the next fraction is taken from the line through the last two
/// (one landing, with the viewport's height as the slope, until there are two).
struct VehicleGalleryLanding {
    /// Where the row's top edge should be, in the scroll view's space, and the row's height.
    let wanted: CGFloat
    let rowHeight: CGFloat
    let viewportHeight: CGFloat
    private(set) var sent: [(fraction: CGFloat, landed: CGFloat)] = []

    init(wanted: CGFloat, rowHeight: CGFloat, viewportHeight: CGFloat) {
        self.wanted = wanted
        self.rowHeight = rowHeight
        self.viewportHeight = viewportHeight
    }

    /// The first fraction to send: the wanted height as a share of the room the row can move in.
    var first: CGFloat {
        let room = viewportHeight - rowHeight
        return room > 0 ? min(max(wanted / room, 0), 1) : 0
    }

    func landed(_ at: CGFloat) -> Bool { abs(at - wanted) <= 1 }

    /// Records where a send landed and gives the next fraction to send, or nil when the row is where it is
    /// wanted or the scroll view has stopped answering (the end of its content).
    mutating func next(after fraction: CGFloat, landed at: CGFloat) -> CGFloat? {
        guard !landed(at) else { return nil }
        sent.append((fraction, at))
        var slope = viewportHeight - rowHeight
        if sent.count >= 2 {
            let (a, b) = (sent[sent.count - 2], sent[sent.count - 1])
            guard abs(b.fraction - a.fraction) > 0.0001, abs(b.landed - a.landed) > 0.5 else { return nil }
            slope = (b.landed - a.landed) / (b.fraction - a.fraction)
        }
        guard slope > 1 else { return nil }
        return fraction + (wanted - at) / slope
    }
}

/// The viewer zooms out of, and back into, the cell of the photo it is showing, when it was opened from the grid.
struct VehicleGalleryZoom: ViewModifier {
    let source: UUID?
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if let source {
            content.navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            content
        }
    }
}
