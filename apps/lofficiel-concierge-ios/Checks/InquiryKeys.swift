import Foundation

/// Compile with GuideProgramme.swift and RequestState.swift. No network or device.
@main struct InquiryKeys {
    static func main() throws {
        let shop = UUID().uuidString.lowercased()
        let item = UUID().uuidString.lowercased()
        let title = "Shop — Title"
        func product(_ slug: String, _ id: String?) -> [String: String] {
            IslandRequest.inquiryContext(kind: "product", subject: title, slug: slug, page: 0, productID: id)
        }
        let selected = product(shop, item)
        precondition(selected == ["slug": shop, "page": "0", "unit": "org:\(shop)",
                                  "org_id": shop, "product_id": item, "guide_key": "product:\(item)"])
        precondition(product(shop, UUID().uuidString)["guide_key"] != selected["guide_key"])
        precondition(product(UUID().uuidString, item)["unit"] != selected["unit"])
        for (slug, id) in [(shop, nil), (shop, "Title"), ("issue", item)] as [(String, String?)] {
            precondition(product(slug, id) == ["slug": slug, "page": "0", "unit": "product:\(title)"])
        }
        for kind in ["piece", "brand", "ad"] {
            let context = IslandRequest.inquiryContext(kind: kind, subject: title, slug: shop,
                                                       page: 14, productID: item)
            precondition(context == ["slug": shop, "page": "14", "unit": "\(kind):\(title)"])
        }
        let request = IslandRequest(id: UUID(), kind: "product", subject: title, context: selected,
                                    createdAt: Date(), status: "unsent")
        let saved = try JSONEncoder().encode(request)
        var restored = try JSONDecoder().decode(IslandRequest.self, from: saved)
        restored.acknowledge("requested")
        precondition(restored.id == request.id && restored.context == selected)
        print("Boutique identity, magazine context and saved request checks passed.")
    }
}
