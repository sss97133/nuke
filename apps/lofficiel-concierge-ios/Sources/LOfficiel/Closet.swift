// Closet.swift — what a guest has collected: pieces from the island's shops and from the magazine's pages.
// Kept on this phone. A shop piece keeps its own key, so its price is read again from the shelf it came from
// (concierge_pieces); a price is never kept past what the shelf still gives. Collection.swift draws it.

import SwiftUI

struct ClosetItem: Identifiable, Codable, Hashable {
    var id: String                 // stable: slug#page#brand#product, or shop#<piece>
    var product: String
    var brand: String?
    var slug: String               // "" for a shop's piece (no source spread)
    var issueTitle: String
    var page: Int
    var savedAt: Date
    var imageURL: String? = nil    // a shop piece's own photograph
    // Optional, so a collection saved by an earlier version still opens.
    var shopID: String? = nil
    var price: Double? = nil
    var currency: String? = nil
    /// What the price is for when the piece is hired: "day". Nil for a piece that is sold.
    var per: String? = nil
    /// The day the shop was read.
    var readAt: Date? = nil
    /// The shop no longer shows it.
    var gone: Bool? = nil

    /// The piece in the shops' own table. Earlier versions kept it only inside `id`.
    var pieceID: UUID? { id.hasPrefix("shop#") ? UUID(uuidString: String(id.dropFirst(5))) : nil }
    var priceText: String? {
        guard gone != true else { return nil }
        return Money.text(price, currency).map { text in per.map { text + " a " + $0 } ?? text }
    }
}

/// One piece as the shelf answers today (concierge_pieces).
struct ShelfPiece: Decodable, Identifiable, Hashable {
    let asked: UUID
    let id: UUID
    let org_id: UUID
    let shop: String?
    let name: String
    let price: Double?
    let currency: String?
    let per: String?
    let image: String?
    let observed_at: Date?
    let found: Int?

    var product: BoutiqueProduct {
        BoutiqueProduct(id: id.uuidString.lowercased(), name: name, description: nil, price: price, currency: currency,
                        image: image, type: nil, colors: [], per: per)
    }

    static func search(_ words: String) async throws -> [ShelfPiece] {
        struct Ask: Encodable { let p_words: String; let p_limit: Int }
        return try await IslandREST.rpc("concierge_pieces", Ask(p_words: words, p_limit: 24), as: ShelfPiece.self, patience: [4, 8])
    }
    static func read(_ ids: [UUID]) async throws -> [ShelfPiece] {
        struct Ask: Encodable { let p_ids: [UUID]; let p_limit: Int }
        return try await IslandREST.rpc("concierge_pieces", Ask(p_ids: ids, p_limit: 60), as: ShelfPiece.self, patience: [10, 20])
    }
}

@MainActor
final class Closet: ObservableObject {
    static let shared = Closet()
    @Published private(set) var items: [ClosetItem] = []
    /// The last reading of the prices failed: what is shown is what was read before.
    @Published private(set) var stale = false
    private let key = "lofficiel.closet.v1"

    private init() {
        #if DEBUG
        // A test starts with nothing collected, and never touches a guest's own.
        if GuideStore.testing { return }
        #endif
        load()
    }

    var count: Int { items.count }

    func save(_ credit: MagazineService.GarmentCredit, issue: MagazineService.Issue, page: Int) {
        let product = credit.product ?? credit.category ?? "Look"
        let id = "\(issue.slug)#\(page)#\(credit.brand ?? "")#\(product)".lowercased()
        // Previous saves used a shorter identifier. Match their fields too.
        guard !items.contains(where: {
            $0.id == id || ($0.slug == issue.slug && $0.page == page && $0.brand == credit.brand && $0.product == product)
        }) else { return }
        items.insert(ClosetItem(id: id, product: product, brand: credit.brand, slug: issue.slug,
                                issueTitle: issue.title, page: page, savedAt: .now), at: 0)
        persist()
    }

    func holds(_ p: BoutiqueProduct) -> Bool { items.contains { $0.id == Self.key(p) } }
    /// Adds a shop's piece, or takes it out again.
    func toggle(_ p: BoutiqueProduct, boutique: String, shopID: String) {
        if let kept = items.first(where: { $0.id == Self.key(p) }) { return remove(kept) }
        items.insert(ClosetItem(id: Self.key(p), product: p.name, brand: boutique, slug: "", issueTitle: boutique,
                                page: 0, savedAt: .now, imageURL: p.image, shopID: shopID.lowercased(),
                                price: p.price, currency: p.currency, per: p.per), at: 0)
        persist()
    }
    private static func key(_ p: BoutiqueProduct) -> String { "shop#\(p.id)".lowercased() }

    func remove(_ item: ClosetItem) { items.removeAll { $0.id == item.id }; persist() }

    /// Reads every shop piece again: what it costs today, or that the shop no longer shows it.
    func refresh() async {
        let asked = items.compactMap(\.pieceID)
        guard !asked.isEmpty else { stale = false; return }
        do {
            for start in stride(from: 0, to: asked.count, by: 60) {
                let part = Array(asked[start..<min(start + 60, asked.count)])
                let rows = Dictionary(try await ShelfPiece.read(part).map { ($0.asked, $0) }, uniquingKeysWith: { a, _ in a })
                for id in part {
                    // Found again by key: the guest can remove a piece while the shelf answers.
                    guard let at = items.firstIndex(where: { $0.pieceID == id }) else { continue }
                    guard let row = rows[id] else { items[at].gone = true; continue }
                    items[at].gone = nil
                    items[at].product = row.name
                    items[at].brand = row.shop ?? items[at].brand
                    items[at].shopID = row.org_id.uuidString.lowercased()
                    items[at].price = row.price
                    items[at].currency = row.currency
                    items[at].per = row.per
                    items[at].readAt = row.observed_at
                    items[at].imageURL = row.image ?? items[at].imageURL
                    let current = "shop#\(row.id.uuidString)".lowercased()
                    // A changed price gives a piece a new row. The collection follows it, and never holds it twice.
                    if items[at].id != current {
                        if items.contains(where: { $0.id == current }) { items.remove(at: at) } else { items[at].id = current }
                    }
                }
            }
            stale = false
        } catch { stale = !Task.isCancelled }
        persist()
    }

    private func persist() {
        #if DEBUG
        if GuideStore.testing { return }
        #endif
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }
    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ClosetItem].self, from: data) else { return }
        items = decoded
    }
}

// ─── What it comes to ────────────────────────────────────────────────────────

/// The European Central Bank's day rates, as fx_rates keeps them: dollars for one of each.
@MainActor @Observable final class ExchangeRates {
    static let shared = ExchangeRates()
    private(set) var dollars: [String: Double] = [:]
    private(set) var day: String?

    func refresh() async {
        struct Row: Decodable { let base_currency: String; let rate: Double; let rate_date: String }
        guard let data = try? await IslandREST.get("fx_rates", query: [
            .init(name: "select", value: "base_currency,rate,rate_date"), .init(name: "provider", value: "eq.ecb"),
            .init(name: "quote_currency", value: "eq.USD"), .init(name: "order", value: "rate_date.desc"), .init(name: "limit", value: "24"),
        ]), let rows = try? JSONDecoder().decode([Row].self, from: data), let newest = rows.first?.rate_date else { return }
        dollars = Dictionary(rows.filter { $0.rate_date == newest }.map { ($0.base_currency, $0.rate) }, uniquingKeysWith: { a, _ in a })
        dollars["USD"] = 1
        day = newest
    }

    func euros(_ amount: Double, _ currency: String) -> Double? {
        if currency == "EUR" { return amount }
        guard let one = dollars[currency], let euro = dollars["EUR"], euro > 0 else { return nil }
        return amount * one / euro
    }
}

/// The sum in euros, and everything it leaves out. Money of another kind is turned into euros only at a dated rate.
struct CollectionCost {
    var euros = 0.0
    var added = 0, converted = 0, hired = 0, onRequest = 0, gone = 0
    /// Priced in money no rate is held for: named in its own currency beside the sum.
    var apart: [String: Double] = [:]

    @MainActor init(_ items: [ClosetItem], rates: ExchangeRates = .shared) {
        for item in items {
            if item.gone == true { gone += 1; continue }
            guard let price = item.price, price > 0, let currency = item.currency else { onRequest += 1; continue }
            if item.per != nil { hired += 1; continue }
            if let value = rates.euros(price, currency) {
                euros += value; added += 1
                if currency != "EUR" { converted += 1 }
            } else { apart[currency, default: 0] += price }
        }
    }

    /// "€12,480", or "About €12,480" when some of it was turned into euros.
    var total: String? {
        guard added > 0 else { return nil }
        let text = euros.formatted(.currency(code: "EUR").precision(.fractionLength(0)))
        return converted > 0 ? "About " + text : text
    }
    /// What the sum leaves out, one line each.
    @MainActor var notes: [String] {
        var lines: [String] = []
        for (currency, sum) in apart.sorted(by: { $0.key < $1.key }) { if let text = Money.text(sum.rounded(), currency) { lines.append("Plus " + text) } }
        if onRequest > 0 { lines.append(onRequest == 1 ? "1 piece is priced on request" : "\(onRequest) pieces are priced on request") }
        if hired > 0 { lines.append(hired == 1 ? "1 is for hire and isn’t in the total" : "\(hired) are for hire and aren’t in the total") }
        if gone > 0 { lines.append(gone == 1 ? "1 is no longer shown by its shop" : "\(gone) are no longer shown by their shops") }
        if converted > 0, let day = ExchangeRates.shared.day { lines.append("Euros at the central bank’s rate of " + IslandDay.label(day, "d MMMM")) }
        return lines
    }
}
