// DaySquares.swift — the app's one day square. The garage card draws a year of them in week columns; an agent's
// photo reads draw 7 or 30 in a row and 90 in week columns. One drawing, one ramp (HeatRamp), one scale rule.

import SwiftUI

struct DaySquares: View {
    /// The grid the squares sit in; a window shorter than the grid leaves the rest blank, so squares keep one size.
    let columns: Int
    let rows: Int
    /// The first square drawn (week columns start mid-week) and how many days follow it.
    var first = 0
    let count: Int
    /// Heat step by square. A day that happened with nothing recorded is heat 0, never a gap.
    var heat: [Int: Int] = [:]
    var outlines: [(square: Int, color: Color)] = []
    /// Squares that say which, not how much: their own colour, or a dot of it for the lesser kind of day.
    var marks: [Int: Mark] = [:]

    struct Mark: Equatable { let color: Color; var dot = false }

    private static let bleed: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            // An edge square's outline runs past the grid, so the canvas does too.
            context.translateBy(x: Self.bleed, y: Self.bleed)
            // A square is 0.84 of its cell, as on the web (viewBox units of one cell).
            let unit = min((size.width - 2 * Self.bleed) / (CGFloat(columns) - 0.16),
                           (size.height - 2 * Self.bleed) / (CGFloat(rows) - 0.16))
            let side = unit * 0.84
            let radius = unit * 0.15
            func rect(_ i: Int, inset: CGFloat = 0) -> CGRect {
                CGRect(x: CGFloat(i / rows) * unit - inset, y: CGFloat(i % rows) * unit - inset,
                       width: side + inset * 2, height: side + inset * 2)
            }
            let empty = HeatRamp.color(0)
            for i in first..<(first + max(0, count)) {
                context.fill(Path(roundedRect: rect(i), cornerRadius: radius), with: .color(empty))
            }
            for (i, step) in heat {
                context.fill(Path(roundedRect: rect(i), cornerRadius: radius), with: .color(HeatRamp.color(step)))
            }
            for (i, mark) in marks {
                let inset = mark.dot ? -side * 0.24 : 0
                context.fill(Path(roundedRect: rect(i, inset: inset), cornerRadius: mark.dot ? side * 0.26 : radius),
                             with: .color(mark.color))
            }
            for o in outlines {
                context.stroke(Path(roundedRect: rect(o.square, inset: unit * 0.08), cornerRadius: unit * 0.2),
                               with: .color(o.color), lineWidth: max(1, unit * 0.16))
            }
        }
        .padding(-Self.bleed)
        .aspectRatio((CGFloat(columns) - 0.16) / (CGFloat(rows) - 0.16), contentMode: .fit)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three steps at the quartiles of a set's active days, so every strip in the set compares (the web's `garageAxis`).
enum DayHeat {
    static func steps(_ totals: [Int]) -> [Int] {
        let active = totals.filter { $0 > 0 }.sorted()
        func at(_ q: Double) -> Int {
            active.isEmpty ? 1 : active[min(active.count - 1, Int((q * Double(active.count)).rounded(.down)))]
        }
        return [at(0.25), at(0.5), at(0.75)]
    }

    /// Heat 3 … 6: one step up above each quartile.
    static func heat(_ total: Int, steps: [Int]) -> Int { 3 + steps.filter { total > $0 }.count }
}
