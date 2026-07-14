// Boutique.swift — the NATIVE storefront. Tapping "Browse the boutique" opens
// here, IN the app — never Safari (L1). Reads the live feed
// GET /api/mag/shop/<orgId>?page=N&type=<optional> (James Perse St Barth =
// 2,739 products). Didot masthead, category chips, a paginated product grid,
// and a product detail whose only checkout is the concierge inquiry.

import SwiftUI

struct BoutiqueProduct: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String?
    let price: Double?
    let currency: String?
    let image: String?
    let type: String?
    let colors: [String]

    var priceText: String? {
        guard let p = price, p > 0 else { return nil }
        let sym = (currency == "USD" || currency == nil) ? "$" : "\(currency!) "
        return "\(sym)\(Int(p))"
    }
}

enum BoutiqueService {
    struct Page {
        let boutique: String
        let total: Int
        let types: [(type: String, n: Int)]
        let products: [BoutiqueProduct]
        let page: Int
    }

    static func shop(orgId: String, page: Int = 1, type: String? = nil) async throws -> Page {
        var comps = URLComponents(string: "\(MagazineService.webBase)/api/mag/shop/\(orgId)")!
        comps.queryItems = [.init(name: "page", value: "\(page)")] + (type.map { [URLQueryItem(name: "type", value: $0)] } ?? [])
        let (data, resp) = try await URLSession.shared.data(from: comps.url!)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Boutique", code: -1, userInfo: [NSLocalizedDescriptionKey: "shop fetch failed"])
        }
        let types: [(String, Int)] = ((j["types"] as? [[String: Any]]) ?? []).compactMap {
            guard let t = $0["type"] as? String else { return nil }
            return (t, ($0["n"] as? Int) ?? 0)
        }
        let products: [BoutiqueProduct] = ((j["products"] as? [[String: Any]]) ?? []).compactMap { p in
            guard let id = p["id"] as? String, let name = p["name"] as? String else { return nil }
            // image is {url:…} in the feed; tolerate a bare string too.
            let img: String? = (p["image"] as? [String: Any])?["url"] as? String ?? p["image"] as? String
            return BoutiqueProduct(
                id: id, name: name, description: p["description"] as? String,
                price: (p["price"] as? Double) ?? (p["price"] as? Int).map(Double.init),
                currency: p["currency"] as? String, image: img, type: p["type"] as? String,
                colors: (p["colors"] as? [String]) ?? [])
        }
        return Page(boutique: (j["boutique"] as? String) ?? "Boutique",
                    total: (j["total"] as? Int) ?? products.count, types: types, products: products,
                    page: (j["page"] as? Int) ?? page)
    }
}

// ─── The storefront ──────────────────────────────────────────────────────────

struct BoutiqueSheet: View {
    let orgId: String
    let fallbackName: String
    let onClose: () -> Void

    @State private var boutique = ""
    @State private var total = 0
    @State private var types: [(type: String, n: Int)] = []
    @State private var products: [BoutiqueProduct] = []
    @State private var selectedType: String?
    @State private var page = 1
    @State private var loading = false
    @State private var reachedEnd = false
    @State private var detail: BoutiqueProduct?

    private let cols = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.roomInkFaint.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 10).padding(.bottom, 6)
            header
            if !types.isEmpty { typeChips }
            Divider().overlay(Color.roomHairline).padding(.top, 8)
            grid
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.roomBackground.ignoresSafeArea())
        .task { if products.isEmpty { await load(reset: true) } }
        .sheet(item: $detail) { p in
            BoutiqueProductDetail(orgId: orgId, product: p, boutique: boutique.isEmpty ? fallbackName : boutique)
                .presentationDetents([.large]).presentationBackground(.ultraThinMaterial)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow("The boutique · St Barth")
                Text(boutique.isEmpty ? fallbackName : boutique).font(.didot(28)).foregroundStyle(Color.roomInk)
                if total > 0 { Text("\(total) pieces").font(.avenir(10, .medium)).foregroundStyle(Color.roomInkFaint) }
            }
            Spacer()
            Button { onClose() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 4)
    }

    private var typeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", n: total, active: selectedType == nil) { pick(nil) }
                ForEach(types, id: \.type) { t in
                    chip(t.type, n: t.n, active: selectedType == t.type) { pick(t.type) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10)
        }
    }
    private func chip(_ label: String, n: Int, active: Bool, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.select(); tap() } label: {
            HStack(spacing: 5) {
                Text(label).font(.avenir(12, .medium))
                Text("\(n)").font(.avenir(9, .semibold)).foregroundStyle(active ? Color.roomBackground.opacity(0.7) : Color.roomInkFaint)
            }
            .foregroundStyle(active ? Color.roomBackground : Color.roomInk)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(active ? Color.roomInk : Color.clear, in: .capsule)
            .overlay(Capsule().stroke(active ? Color.clear : Color.roomHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(products) { p in
                    Button { Haptics.select(); detail = p } label: { card(p) }.buttonStyle(.plain)
                        .onAppear { if p.id == products.last?.id { Task { await load(reset: false) } } }
                }
            }
            .padding(20)
            if loading { ProgressView().tint(Color.roomInkSoft).padding(.bottom, 24) }
        }
        .scrollIndicators(.hidden)
    }

    private func card(_ p: BoutiqueProduct) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.white
                if let img = p.image, let u = URL(string: img) {
                    CachedAsyncImage(url: u) { i in i.resizable().scaledToFit() } placeholder: { ProgressView().tint(Color.roomInkSoft) }
                }
            }
            .aspectRatio(0.8, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline))
            Text(p.name).font(.avenir(12, .medium)).foregroundStyle(Color.roomInk).lineLimit(2)
            if let price = p.priceText { Text(price).font(.avenir(11, .semibold)).foregroundStyle(Color.roomInkSoft) }
        }
    }

    private func pick(_ type: String?) {
        guard type != selectedType else { return }
        selectedType = type; products = []; page = 1; reachedEnd = false
        Task { await load(reset: true) }
    }
    private func load(reset: Bool) async {
        guard !loading, reset || !reachedEnd else { return }
        loading = true; defer { loading = false }
        let next = reset ? 1 : page + 1
        guard let result = try? await BoutiqueService.shop(orgId: orgId, page: next, type: selectedType) else { return }
        boutique = result.boutique; total = result.total
        if types.isEmpty { types = result.types }
        if reset { products = result.products } else { products += result.products }
        page = next
        if result.products.isEmpty { reachedEnd = true }
    }
}

// ─── Product detail — the only checkout is a human ───────────────────────────

private struct BoutiqueProductDetail: View {
    let orgId: String
    let product: BoutiqueProduct
    let boutique: String
    @Environment(\.dismiss) private var dismiss
    @State private var enquiring = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack {
                    Color.white
                    if let img = product.image, let u = URL(string: img) {
                        CachedAsyncImage(url: u) { i in i.resizable().scaledToFit() } placeholder: { ProgressView().tint(Color.roomInkSoft) }
                    }
                }
                .frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline))

                VStack(alignment: .leading, spacing: 6) {
                    Text(boutique.uppercased()).font(.avenir(10, .semibold)).kerning(1.2).foregroundStyle(Color.roomRed)
                    Text(product.name).font(.didot(24)).tracking(-0.2).foregroundStyle(Color.roomInk)
                    if let price = product.priceText { Text(price).font(.avenir(15, .medium)).foregroundStyle(Color.roomInk) }
                }
                if let d = product.description, !d.isEmpty {
                    Text(d).font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)
                }
                if enquiring {
                    InquiryForm(subjectKind: "product", subject: "\(boutique) — \(product.name)", slug: orgId, page: 0)
                } else {
                    Button { Haptics.select(); enquiring = true } label: {
                        Text("Order via concierge").font(.avenir(15, .semibold)).foregroundStyle(Color.roomBackground)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Color.roomRed, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    Button { Haptics.commit(); Closet.shared.saveProduct(product, boutique: boutique) } label: {
                        Label("Save to closet", systemImage: "bookmark").font(.avenir(13, .medium)).foregroundStyle(Color.roomInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background(Color.roomBackground.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
                    .padding(10).background(.ultraThinMaterial, in: .circle)
            }
            .padding(16)
        }
    }
}
