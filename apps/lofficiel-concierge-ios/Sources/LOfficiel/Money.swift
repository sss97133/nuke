// Money.swift — the one way this app writes a price.

import Foundation

enum Money {
    /// "€1,250", "$12.50", "COP 390,000": the currency's own sign, whole or with both decimals.
    /// Nil without an amount or its currency, because a number alone isn't a price.
    static func text(_ value: Double?, _ currency: String?) -> String? {
        guard let value, value > 0, let currency, currency.count == 3 else { return nil }
        return value.formatted(.currency(code: currency).precision(.fractionLength(value == value.rounded() ? 0 : 2)))
    }
}
