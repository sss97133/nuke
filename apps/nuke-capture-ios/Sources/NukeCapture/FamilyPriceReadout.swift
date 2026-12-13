import SwiftUI

/// A family-wide fit uses different venues and time windows than the pace chart.
/// Keep the two annual sample sizes and the actual (asymmetric) bounds together.
struct FamilyPriceReadout: View {
    let index: FamilyIndex
    let family: String

    static func percent(_ value: Double) -> String {
        String(format: "%+.1f%%", locale: Locale(identifier: "en_US_POSIX"), value * 100)
    }

    static func supported(_ verdict: String, _ change: Double?, _ lo: Double?, _ hi: Double?) -> Bool {
        guard let change, let lo, let hi, lo <= change, change <= hi else { return false }
        switch verdict {
        case "up": return lo > 0
        case "down": return hi < 0
        case "flat": return lo <= 0 && hi >= 0 && hi - lo <= 0.100001
        default: return false
        }
    }

    var hasEstimate: Bool {
        !index.stale && index.fittedAt.flatMap { ProfileClock.date($0) } != nil &&
            index.nLast >= 30 && index.nPrior >= 30 &&
            Self.supported(index.verdict, index.change, index.lo, index.hi)
    }

    var answer: String {
        if index.stale { return "Update overdue" }
        guard hasEstimate, let change = index.change else { return "No clear change established" }
        return index.verdict == "flat" ? "Roughly flat" : Self.percent(change)
    }

    var bounds: String? {
        guard hasEstimate, let lo = index.lo, let hi = index.hi else { return nil }
        return "95% range \(Self.percent(lo)) to \(Self.percent(hi))"
    }

    private func segment(_ item: FamilyIndex.Segment) -> String {
        let counts = "\(item.nPrior) → \(item.nLast)"
        guard item.nPrior >= 15, item.nLast >= 15, let change = item.change,
              Self.supported(item.verdict, item.change, item.lo, item.hi) else {
            return "\(item.label) · unclear · \(counts)"
        }
        let label = item.verdict == "flat" ? "flat" : Self.percent(change)
        return "\(item.label) \(label) · \(counts)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("All \(family) · adjusted prices · 12 months")
                .font(.subheadline.weight(.semibold))
            Text(answer).font(.title3.bold().monospacedDigit())
            if let bounds { Text(bounds).font(.footnote.monospacedDigit()) }
            Text("\(index.nPrior.formatted()) sales in the prior 12 months → \(index.nLast.formatted()) in the latest 12")
                .font(.footnote.monospacedDigit())
            if let fitted = index.fittedAt, ProfileClock.date(fitted) != nil {
                Text("All tracked venues · fitted \(MarketLineText.day(fitted, withYear: true))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if hasEstimate {
                Text("Adjusts for model, mileage and venue mix. Coverage can change. Individual cars can move differently.")
                    .font(.caption).foregroundStyle(.secondary)
                if !index.segments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(index.segments) { item in
                                Text(segment(item)).font(.caption.monospacedDigit())
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                        }
                    }
                }
            } else if !index.stale {
                Text("A direction needs at least 30 sales in each year, 150 since 2016 and a clear range.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
