import Foundation

/// A sale, rather than a representative model string, belongs to a comparison
/// group. Count the same dated sales on the map, in the chart and at each drill.
struct LedgerSaleGroups {
    struct Scope: Equatable {
        let make: String
        let familyKey: String
        let family: String?
        let axis: FamilyFacetAxis
        let era: String?
    }

    typealias Sale = FamilySalesData.Sale
    let scope: Scope
    let nodes: [LedgerNode]
    let eligible: [Sale]
    private let byLabel: [String: [Sale]]

    init(scope: Scope, sales: [Sale]) {
        self.scope = scope
        var rows: [Sale] = []
        var buckets: [String: [Sale]] = [:]
        var classified: [String: String] = [:]
        for sale in sales {
            if Task.isCancelled { break }
            guard sale.usd >= FamilySalesData.priceFloor, let year = sale.year, (1886...2100).contains(year),
                  FamilyEraCohort.matches(year: year, eraId: scope.era) else { continue }
            let key = "\(year)|\(sale.model ?? "")"
            let name: String
            if let cached = classified[key] {
                name = cached
            } else {
                let profile = VehicleFacetClassifier.classify(make: scope.make, familyLabel: scope.family,
                                                               rawModel: sale.model, year: sale.year)
                name = scope.axis.label(for: profile)
                classified[key] = name
            }
            rows.append(sale)
            buckets[name, default: []].append(sale)
        }
        eligible = rows
        byLabel = buckets
        nodes = Self.nodes(buckets)
    }

    func sales(label: String?, year: Int? = nil) -> [Sale] {
        let rows = label.map { byLabel[$0] ?? [] } ?? eligible
        guard let year else { return rows }
        return rows.filter { $0.year == year }
    }

    func years(label: String?) -> [LedgerNode] {
        Self.nodes(Dictionary(grouping: sales(label: label)) { String($0.year ?? 0) })
    }

    private static func nodes(_ groups: [String: [Sale]]) -> [LedgerNode] {
        groups.compactMap { name, rows -> LedgerNode? in
            let prices = rows.map(\.usd).sorted()
            guard !prices.isEmpty else { return nil }
            let middle = prices.count / 2
            let median = prices.count.isMultiple(of: 2) ? (prices[middle - 1] + prices[middle]) / 2 : prices[middle]
            let value = prices.reduce(0, +)
            return LedgerNode(name: name, count: prices.count, value: value, median_price: median,
                              min_price: prices.first, max_price: prices.last,
                              sold_count: prices.count, auction_count: nil, avg_bids: nil, avg_watchers: nil,
                              usd: value, sold_any: prices.count, dated: prices.count)
        }.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
}

extension FamilyFacetAxis {
    func label(for classification: VehicleFacetClassification) -> String {
        switch self {
        case .raw: return "Unspecified"
        case .series: return classification.series ?? "Unspecified series"
        case .trim: return classification.trim ?? "Unspecified trim"
        case .body: return classification.body ?? "Unspecified body"
        }
    }
}
