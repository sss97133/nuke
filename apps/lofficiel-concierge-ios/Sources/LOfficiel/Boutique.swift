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
    /// What it is rented by: "day". Nil for a piece that is sold.
    var per: String?

    var priceText: String? { Money.text(price, currency).map { text in per.map { text + " a " + $0 } ?? text } }
}

struct IgFeedPost: Identifiable, Hashable {
    let id: String
    let url: String
    let caption: String?
    let dateText: String?
    let permalink: String?
}

struct BoutiqueInstagram {
    let handle: String
    let status: String          // connected | expired — rendered honestly, never faked
    let syncedAgo: String?
    let posts: [IgFeedPost]
}

enum BoutiqueService {
    /// Rows the feed sends per page.
    static let pageSize = 60
    /// A kind of piece: as the shop stores it, to ask for it, and in words to read ("T-SHIRT SS", "T-shirt SS").
    struct Kind { let type: String; let label: String; let n: Int }
    struct Page {
        let boutique: String
        let total: Int
        let types: [Kind]
        let products: [BoutiqueProduct]
        let page: Int
        let instagram: BoutiqueInstagram?
    }

    static func shop(orgId: String, page: Int = 1, type: String? = nil) async throws -> Page {
        var comps = URLComponents(string: "\(MagazineService.webBase)/api/mag/shop/\(orgId)")!
        comps.queryItems = [.init(name: "page", value: "\(page)")] + (type.map { [URLQueryItem(name: "type", value: $0)] } ?? [])
        let (data, resp) = try await Net.read(comps.url!)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Boutique", code: -1, userInfo: [NSLocalizedDescriptionKey: "shop fetch failed"])
        }
        let types: [Kind] = ((j["types"] as? [[String: Any]]) ?? []).compactMap {
            guard let t = $0["type"] as? String else { return nil }
            return Kind(type: t, label: $0["label"] as? String ?? t, n: $0["n"] as? Int ?? 0)
        }
        let products: [BoutiqueProduct] = ((j["products"] as? [[String: Any]]) ?? []).compactMap { p in
            guard let id = p["id"] as? String, let name = p["name"] as? String else { return nil }
            // image is {url:…} in the feed; tolerate a bare string too.
            let img: String? = (p["image"] as? [String: Any])?["url"] as? String ?? p["image"] as? String
            // Something for hire has a rate in place of a price.
            let rate = p["rate"] as? [String: Any], money = rate ?? p
            return BoutiqueProduct(
                id: id, name: name, description: p["description"] as? String,
                price: (money["price"] as? Double) ?? (money["price"] as? Int).map(Double.init),
                currency: money["currency"] as? String ?? p["currency"] as? String, image: img, type: p["type"] as? String,
                colors: (p["colors"] as? [String]) ?? [], per: rate?["per"] as? String)
        }
        var instagram: BoutiqueInstagram? = nil
        if let ig = j["instagram"] as? [String: Any], let handle = ig["handle"] as? String {
            let df = ISO8601DateFormatter(); df.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            let out = DateFormatter(); out.dateFormat = "MMM d, yyyy"
            let posts: [IgFeedPost] = ((ig["posts"] as? [[String: Any]]) ?? []).compactMap { m in
                guard let id = m["id"] as? String, let url = m["url"] as? String else { return nil }
                let taken = (m["taken_at"] as? String).flatMap { df.date(from: $0) ?? plain.date(from: $0) }
                return IgFeedPost(id: id, url: url, caption: m["caption"] as? String,
                                  dateText: taken.map { out.string(from: $0) }, permalink: m["permalink"] as? String)
            }
            var ago: String? = nil
            if let syncedRaw = ig["synced_at"] as? String, let d = df.date(from: syncedRaw) ?? plain.date(from: syncedRaw) {
                let mins = max(0, Int(Date().timeIntervalSince(d) / 60))
                ago = mins < 60 ? "synced \(mins)m ago" : mins < 1440 ? "synced \(mins / 60)h ago" : "synced \(mins / 1440)d ago"
            }
            if !posts.isEmpty {
                instagram = BoutiqueInstagram(handle: handle, status: (ig["status"] as? String) ?? "connected",
                                              syncedAgo: ago, posts: posts)
            }
        }
        return Page(boutique: (j["boutique"] as? String) ?? "Boutique",
                    total: (j["total"] as? Int) ?? products.count, types: types, products: products,
                    page: (j["page"] as? Int) ?? page, instagram: instagram)
    }
}

// ─── The storefront ──────────────────────────────────────────────────────────

struct BoutiqueSheet: View {
    let orgId: String
    let fallbackName: String
    let onClose: () -> Void

    /// What the island's list of shops and menus says of this one. A menu has sections and no pictures, so it reads as a list.
    private var catalogue: Shelves.Catalogue? { Shelves.shared.shelf(orgId) }
    private var isMenu: Bool { catalogue?.isMenu ?? false }
    /// The name on the page it was opened from.
    private var name: String { fallbackName.isEmpty ? boutique : fallbackName }

    @State private var boutique = ""
    @State private var total = 0
    @State private var types: [BoutiqueService.Kind] = []
    @State private var products: [BoutiqueProduct] = []
    @State private var selectedType: String?
    @State private var page = 1
    @State private var loading = false
    @State private var reachedEnd = false
    @State private var detail: BoutiqueProduct?
    @ObservedObject private var closet = Closet.shared
    @State private var loadFailed = false
    @State private var ig: BoutiqueInstagram?
    @State private var igOpen: IgFeedPost?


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
        .task { if products.isEmpty { await open() } }
        .fullScreenCover(item: $igOpen) { start in
            if let ig { IgFeedPager(feed: ig, start: start) { igOpen = nil } }
        }
        .sheet(item: $detail) { p in
            BoutiqueProductDetail(orgId: orgId, product: p, boutique: name)
                .presentationDetents([.large]).presentationBackground(.ultraThinMaterial)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(isMenu ? "The menu · St Barth" : "The web shop")
                Text(name).font(.didot(28)).foregroundStyle(Color.roomInk)
                if total > 0 {
                    Text([isMenu ? "\(total) on the menu" : total == 1 ? "1 piece" : "\(total.formatted()) pieces", catalogue?.asOf.map { "as of " + $0 }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.avenir(12, .medium)).foregroundStyle(Color.roomInkFaint)
                }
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
                ForEach(isMenu ? menuOrder.compactMap { s in types.first { $0.type == s } } : types, id: \.type) { t in
                    chip(t.label, n: t.n, active: selectedType == t.type) { pick(t.type) }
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
            if let ig { igSection(ig) }
            if isMenu { menu } else {
                LazyVGrid(columns: PieceCard.columns, spacing: 18) {
                    ForEach(products) { p in
                        PieceCard(picture: p.image.flatMap(URL.init(string:)), shop: nil, name: p.name, price: p.priceText,
                                  saved: closet.holds(p), id: p.id, open: { detail = p },
                                  toggle: { closet.toggle(p, boutique: name, shopID: orgId) })
                            .onAppear { if p.id == products.last?.id { Task { await load(reset: false) } } }
                    }
                }
                .padding(20)
            }
            if loadFailed && products.isEmpty && !loading {
                VStack(spacing: 10) {
                    Text(isMenu ? "The menu didn’t answer." : "The boutique didn’t answer.")
                        .font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
                    Button { Haptics.touch(); Task { await open() } } label: {
                        Text("Try again").font(.avenir(13, .semibold)).foregroundStyle(Color.roomRed)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
            if loading { ProgressView().tint(Color.roomInkSoft).padding(.bottom, 24) }
        }
        .scrollIndicators(.hidden)
    }

    /// The sections in the menu's own order. What it lists under none comes last.
    private var menuOrder: [String] {
        let own = catalogue?.sections ?? [], here = types.map(\.type)
        return own.filter(here.contains) + here.filter { !own.contains($0) }
    }
    private var menu: some View {
        let named = Dictionary(grouping: products) { $0.type ?? "" }
        let order = menuOrder.filter { named[$0] != nil }
        let loose = products.filter { p in !order.contains(p.type ?? "") }
        return LazyVStack(alignment: .leading, spacing: 28) {
            ForEach(order, id: \.self) { course($0, named[$0] ?? []) }
            if !loose.isEmpty { course(order.isEmpty ? nil : "Also on the menu", loose) }
        }
        .padding(20)
        .accessibilityIdentifier("shelf.menu")
    }
    private func course(_ title: String?, _ dishes: [BoutiqueProduct]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title { Text(title).font(.didot(20)).foregroundStyle(Color.roomInk).accessibilityAddTraits(.isHeader) }
            ForEach(dishes) { dish in
                VStack(alignment: .leading, spacing: 3) {
                    Text(dish.name).font(.avenir(15, .medium)).foregroundStyle(Color.roomInk)
                    if let text = dish.description, !text.isEmpty { Text(text).font(.avenir(13)).foregroundStyle(Color.roomInkSoft) }
                    if let price = dish.priceText { Text(price).font(.avenir(13, .semibold)).foregroundStyle(Color.roomInkSoft) }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The org's own Instagram — their physics (square grid, 1pt gutters), our
    /// provenance (owner-verified line, mirrored media, honest freshness).
    private func igSection(_ feed: BoutiqueInstagram) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("On Instagram · @\(feed.handle)")
                Spacer()
                Text(feed.status == "connected" ? (feed.syncedAgo ?? "") : "reconnect needed")
                    .font(.avenir(9, .medium))
                    .foregroundStyle(feed.status == "connected" ? Color.roomInkFaint : .orange)
            }
            .padding(.horizontal, 20)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)], spacing: 1) {
                ForEach(feed.posts) { post in
                    Button { Haptics.select(); igOpen = post } label: {
                        ZStack {
                            Color.roomHairline.opacity(0.3)
                            if let u = URL(string: post.url) {
                                CachedAsyncImage(url: u) { i in i.resizable().scaledToFill() } placeholder: { ProgressView().tint(Color.roomInkSoft) }
                            }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .clipped()
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider().overlay(Color.roomHairline).padding(.top, 12)
        }
        .padding(.top, 14)
    }

    private func pick(_ type: String?) {
        guard type != selectedType else { return }
        selectedType = type; products = []; page = 1; reachedEnd = false
        Task { await open() }
    }
    /// A shop loads as the guest scrolls. A menu is read whole, or its sections would fill in out of order.
    private func open() async {
        await load(reset: true)
        guard isMenu, !loadFailed else { return }
        for _ in 1..<max(1, min(8, (total + BoutiqueService.pageSize - 1) / BoutiqueService.pageSize)) { await load(reset: false) }
    }
    private func load(reset: Bool) async {
        guard !loading, reset || !reachedEnd else { return }
        loading = true; defer { loading = false }
        let next = reset ? 1 : page + 1
        guard let result = try? await BoutiqueService.shop(orgId: orgId, page: next, type: selectedType) else {
            // A blank grid must not be the failure state (audit blocker #10).
            loadFailed = true
            return
        }
        loadFailed = false
        boutique = result.boutique; total = result.total
        if types.isEmpty { types = result.types }
        if reset { products = result.products; if let feed = result.instagram { ig = feed } } else { products += result.products }
        page = next
        if result.products.isEmpty { reachedEnd = true }
    }
}

/// Everything the shelf holds of one piece: every photograph, its words, and when the shop was read.
struct WholePiece {
    let images: [URL]
    let description: String?
    let readAt: Date?
    let soldOut: Bool

    func line(priced: Bool) -> String? {
        let read = readAt.map { "Read from the web shop " + IslandDay.label(IslandDay.key($0), "d MMMM") }
        let parts = [soldOut ? "Listed as sold out" : nil, priced || soldOut ? read : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func read(_ org: String, _ id: String) async -> WholePiece? {
        guard let data = try? await IslandREST.get("rpc/mag_shop_products", query: [
            .init(name: "p_org", value: org), .init(name: "p_id", value: id), .init(name: "p_limit", value: "1"),
        ]), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = (j["products"] as? [[String: Any]])?.first else { return nil }
        let media = (p["media"] as? [String: Any])?["images"] as? [Any] ?? p["media"] as? [Any] ?? []
        let facts = p["structured_data"] as? [String: Any]
        let stock = (facts?["availability"] as? [String: Any])?["in_stock"] as? Bool ?? facts?["available"] as? Bool
        var seen = Set<String>()
        return WholePiece(images: media.compactMap { ($0 as? String) ?? ($0 as? [String: Any])?["url"] as? String }
                            .filter { seen.insert($0).inserted }.compactMap(URL.init(string:)),
                          description: p["description"] as? String, readAt: LooseDate.parse(p["observed_at"] as? String), soldOut: stock == false)
    }
}

// ─── Product detail — the only checkout is a human ───────────────────────────

struct BoutiqueProductDetail: View {
    let orgId: String
    let product: BoutiqueProduct
    let boutique: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var closet = Closet.shared
    @State private var enquiring = false
    @State private var photoIsGone = false
    @State private var whole: WholePiece?

    private var pictures: [URL] {
        if let all = whole?.images, all.count > 1 { return all }
        return product.image.flatMap(URL.init(string:)).map { [$0] } ?? []
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if pictures.count > 1 {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(pictures, id: \.self) { u in
                                CachedAsyncImage(url: u.shown(400)) { $0.resizable().scaledToFit() } placeholder: { Color.roomHairline.opacity(0.4) }
                                    .containerRelativeFrame(.horizontal).frame(height: 360)
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned).scrollIndicators(.visible).frame(height: 372)
                    .accessibilityElement(children: .ignore).accessibilityLabel("\(pictures.count) photographs of \(product.name)")
                    .accessibilityIdentifier("piece.pictures")
                } else if let u = pictures.first, !photoIsGone {
                    // The frame follows the picture, so nothing pads its sides.
                    CachedAsyncImage(url: u.shown(400), onFailure: { photoIsGone = true }) { i in
                        i.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline))
                    } placeholder: { ProgressView().tint(Color.roomInkSoft) }
                    .frame(maxWidth: .infinity).frame(height: 360)
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(boutique.uppercased()).font(.avenir(10, .semibold)).kerning(1.2).foregroundStyle(Color.roomRed)
                    Text(product.name).font(.didot(24)).tracking(-0.2).foregroundStyle(Color.roomInk)
                    Text(product.priceText ?? "Price on request").font(.avenir(15, .medium)).foregroundStyle(Color.roomInk)
                        .accessibilityIdentifier("piece.price")
                    if let line = whole?.line(priced: product.priceText != nil) { Text(line).font(.avenir(12)).foregroundStyle(Color.roomInkSoft) }
                }
                if enquiring {
                    InquiryForm(subjectKind: "product", subject: "\(boutique) — \(product.name)",
                                slug: orgId, page: 0, productID: product.id, priceText: product.priceText)
                } else {
                    Button { Haptics.select(); enquiring = true } label: {
                        Text("Request this piece").font(.avenir(15, .semibold)).foregroundStyle(Color.roomBackground)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Color.roomRed, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    let saved = closet.holds(product)
                    Button { Haptics.commit(); closet.toggle(product, boutique: boutique, shopID: orgId) } label: {
                        Label(saved ? "In your collection" : "Add to your collection", systemImage: saved ? "bookmark.fill" : "bookmark")
                            .font(.avenir(13, .medium)).foregroundStyle(Color.roomInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("piece.collect")
                    .accessibilityHint(saved ? "Takes it out of your collection." : "")
                }
                if let d = product.description ?? whole?.description, !d.isEmpty {
                    Text(d).font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .task { whole = await WholePiece.read(orgId, product.id) }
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


// ─── The feed pager — full-bleed, native paging, the dock, one deliberate exit ↗

struct IgFeedPager: View {
    let feed: BoutiqueInstagram
    let start: IgFeedPost
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(feed.posts) { post in
                            slide(post)
                                .containerRelativeFrame(.vertical)
                                .id(post.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .ignoresSafeArea()
                .onAppear { proxy.scrollTo(start.id, anchor: .top) }
            }
            Button { Haptics.select(); onClose() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(10).background(.white.opacity(0.15), in: .circle)
            }
            .padding(.trailing, 16).padding(.top, 8)
        }
        .statusBarHidden()
    }

    private func slide(_ post: IgFeedPost) -> some View {
        ZStack(alignment: .bottom) {
            if let u = URL(string: post.url) {
                CachedAsyncImage(url: u) { i in i.resizable().scaledToFit() } placeholder: { ProgressView().tint(.white) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 6) {
                if let c = post.caption, !c.isEmpty {
                    Text(c).font(.avenir(13, .regular)).foregroundStyle(.white).lineLimit(4)
                }
                HStack(spacing: 14) {
                    Text("@\(feed.handle)").font(.avenir(10, .semibold))
                    if let d = post.dateText { Text(d).font(.avenir(10, .regular)) }
                    if let link = post.permalink, let u = URL(string: link) {
                        Link(destination: u) {
                            Text("View on Instagram").font(.avenir(10, .semibold))
                        }
                    }
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.bottom, 28).padding(.top, 60)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        }
    }
}
