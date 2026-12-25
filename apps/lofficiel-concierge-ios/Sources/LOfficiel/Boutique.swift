// Boutique.swift — the NATIVE storefront. Tapping "Browse the boutique" opens
// here, IN the app — never Safari (L1). Reads the live feed
// GET /api/mag/shop/<orgId>?page=N&type=<optional> (James Perse St Barth =
// 2,739 products). Didot masthead, category chips, a paginated product grid,
// and a product detail whose only checkout is a question to the house.

import SwiftUI

struct BoutiqueProduct: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let description: String?
    let price: Double?
    let currency: String?
    let image: String?
    let type: String?
    let colors: [String]

    var priceText: String? {
        guard let price, price > 0, let currency else { return nil }
        return Self.figure(price, currency)
    }
    /// A price as the shop gives it, never rounded.
    static func figure(_ price: Double, _ currency: String) -> String {
        (["EUR": "€", "USD": "$", "GBP": "£"][currency] ?? "\(currency) ")
            + (price == price.rounded() ? String(Int(price)) : String(format: "%.2f", price))
    }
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
    let posts: [IgFeedPost]
}

enum BoutiqueService {
    struct Page {
        let boutique: String
        let total: Int
        let types: [(type: String, label: String, n: Int)]
        /// False when the shelf leaves out pieces without a photo: the counts in `types` include those.
        let counted: Bool
        let products: [BoutiqueProduct]
        let page: Int
        let instagram: BoutiqueInstagram?
    }

    static func shop(orgId: String, page: Int = 1, type: String? = nil) async throws -> Page {
        var comps = URLComponents(string: "\(MagazineService.webBase)/api/mag/shop/\(orgId)")!
        comps.queryItems = [.init(name: "page", value: "\(page)")] + (type.map { [URLQueryItem(name: "type", value: $0)] } ?? [])
        let (data, resp) = try await URLSession.shared.data(from: comps.url!)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Boutique", code: -1, userInfo: [NSLocalizedDescriptionKey: "shop fetch failed"])
        }
        let types: [(type: String, label: String, n: Int)] = ((j["types"] as? [[String: Any]]) ?? []).compactMap {
            guard let t = $0["type"] as? String else { return nil }
            return (type: t, label: ($0["label"] as? String) ?? t, n: ($0["n"] as? Int) ?? 0)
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
            if !posts.isEmpty { instagram = BoutiqueInstagram(handle: handle, posts: posts) }
        }
        return Page(boutique: (j["boutique"] as? String) ?? "Boutique",
                    total: (j["total"] as? Int) ?? products.count, types: types,
                    counted: j["total"] as? Int == j["countAll"] as? Int, products: products,
                    page: (j["page"] as? Int) ?? page, instagram: instagram)
    }
}

// ─── Where a shop's name leads ───────────────────────────────────────────────

/// Its catalogue, its page on the island, or nil: then the name is text, not a button.
enum ShopDoor {
    case catalogue(String), place(IslandPlace)

    var label: String {
        switch self {
        case .catalogue: "Browse the boutique"
        case .place: "Details and map"
        }
    }

    /// `holdsPiece`: the caller already shows an item of this shop, so there is a catalogue even if the list was never read.
    /// `places`: false where no guide stands behind the page for a place page to lead back to.
    @MainActor static func of(_ org: String?, holdsPiece: Bool = false, places: Bool) -> ShopDoor? {
        guard let org else { return nil }
        if let shelf = shelf(org) ?? (holdsPiece ? org : nil) { return .catalogue(shelf) }
        guard places else { return nil }
        return IslandLive.shared.places.first { $0.org_id?.lowercased() == org.lowercased() }.map(ShopDoor.place)
    }

    @MainActor private static func shelf(_ org: String) -> String? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SHELF"] == org { return org }
        #endif
        return Shelves.shared.shelf(org)
    }
}

/// A shop's place page over the magazine. What a guest follows from it opens in the guide, so the magazine closes first.
struct ShopPlace: ViewModifier {
    @Binding var place: IslandPlace?
    @Environment(GuideStore.self) private var guide: GuideStore?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var left = false

    func body(content: Content) -> some View {
        content.sheet(item: $place, onDismiss: leave) { shown in
            if let guide {
                NavigationStack {
                    PlacePage(place: shown).toolbar { ToolbarItem(placement: .cancellationAction) { GuideClose() } }
                }
                .environment(guide)
                .preferredColorScheme(scheme)
                .onChange(of: guide.path) { left = true; place = nil }
                .onChange(of: guide.tab) { left = true; place = nil }
            }
        }
    }

    private func leave() {
        guard left else { return }
        left = false
        guide?.sheet = nil
        dismiss()
    }
}

// ─── The storefront ──────────────────────────────────────────────────────────

struct BoutiqueSheet: View {
    let orgId: String
    let fallbackName: String
    let onClose: () -> Void

    @State private var boutique = ""
    @State private var total = 0
    @State private var everything = 0
    @State private var types: [(type: String, label: String, n: Int)] = []
    @State private var counted = true
    @State private var products: [BoutiqueProduct] = []
    @State private var selectedType: String?
    @State private var page = 1
    @State private var loading = false
    @State private var reachedEnd = false
    @State private var detail: BoutiqueProduct?
    @State private var loadFailed = false
    @State private var ig: BoutiqueInstagram?
    @State private var igOpen: IgFeedPost?

    private let cols = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.roomInkFaint.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 10).padding(.bottom, 6)
            header
            if !chips.isEmpty { typeChips }
            Divider().overlay(Color.roomHairline).padding(.top, 8)
            grid
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.roomBackground.ignoresSafeArea())
        .task { if products.isEmpty { await load(reset: true) } }
        .fullScreenCover(item: $igOpen) { start in
            if let ig { IgFeedPager(feed: ig, start: start) { igOpen = nil } }
        }
        .sheet(item: $detail) { p in
            BoutiqueProductDetail(orgId: orgId, product: p, boutique: boutique.isEmpty ? fallbackName : boutique)
                .presentationDetents([.large]).presentationBackground(.ultraThinMaterial)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow(hasPhotos ? "The boutique · St Barth" : "St Barth")
                Text(boutique.isEmpty ? fallbackName : boutique).font(.didot(28)).foregroundStyle(Color.roomInk)
                if total > 0 { Text("\(total) \(hasPhotos ? "piece" : "item")\(total == 1 ? "" : "s")").font(.avenir(10, .medium)).foregroundStyle(Color.roomInkFaint) }
            }
            Spacer()
            Button { onClose() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
                    .frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 20).padding(.bottom, 4)
    }

    /// A section of one item filters nothing; one shop names 1,376 of them.
    private var chips: [(type: String, label: String, n: Int)] { types.filter { $0.n > 1 } }

    private var typeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", n: everything, active: selectedType == nil) { pick(nil) }
                ForEach(chips, id: \.type) { t in
                    chip(t.label, n: counted ? t.n : nil, active: selectedType == t.type) { pick(t.type) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10)
        }
    }
    private func chip(_ label: String, n: Int?, active: Bool, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.select(); tap() } label: {
            HStack(spacing: 5) {
                Text(label).font(.avenir(12, .medium))
                if let n { Text("\(n)").font(.avenir(9, .semibold)).foregroundStyle(active ? Color.roomBackground.opacity(0.7) : Color.roomInkFaint) }
            }
            .foregroundStyle(active ? Color.roomBackground : Color.roomInk)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(active ? Color.roomInk : Color.clear, in: .capsule)
            .overlay(Capsule().stroke(active ? Color.clear : Color.roomHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// The shelf's own sections (a menu's "Entrees", "Desserts"), in the order they first appear; rows without one come last.
    private var sections: [String] {
        let all = products.reduce(into: [String]()) { found, p in
            if p.image == nil, !found.contains(p.type ?? "") { found.append(p.type ?? "") }
        }
        return all.filter { !$0.isEmpty } + all.filter { $0.isEmpty }
    }
    private func heading(_ section: String) -> String? {
        if section.isEmpty { return sections.count > 1 ? "More" : nil }
        return types.first { $0.type == section }?.label ?? section
    }
    private var hasPhotos: Bool { products.isEmpty || products.contains { $0.image != nil } }

    private func opens<Face: View>(_ p: BoutiqueProduct, @ViewBuilder face: () -> Face) -> some View {
        Button { Haptics.select(); detail = p } label: { face() }.buttonStyle(.plain)
    }

    private var grid: some View {
        ScrollView {
            if let ig { igSection(ig) }
            let pictured = products.filter { $0.image != nil }
            if !pictured.isEmpty {
                LazyVGrid(columns: cols, spacing: 18) {
                    ForEach(pictured) { p in opens(p) { card(p) } }
                }
                .padding(20)
            }
            if !sections.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.self) { section in
                        if let title = heading(section) { Eyebrow(title).padding(.top, 20).accessibilityAddTraits(.isHeader) }
                        ForEach(products.filter { $0.image == nil && ($0.type ?? "") == section }) { p in opens(p) { row(p) } }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
            // The end of the list is on screen: the next page.
            LazyVStack {
                if !products.isEmpty && !reachedEnd {
                    Color.clear.frame(height: 1).id(products.count).onAppear { Task { await load(reset: false) } }
                }
            }
            if products.isEmpty && !loading && reachedEnd {
                Text("Nothing on this page right now.").font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
            if loadFailed && !loading {
                VStack(spacing: 10) {
                    Text(products.isEmpty ? "\(fallbackName) didn’t load." : "The rest didn’t load.")
                        .font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
                    Button { Haptics.touch(); Task { await load(reset: products.isEmpty) } } label: {
                        Text("Try again").font(.avenir(13, .semibold)).foregroundStyle(Color.roomRed)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
            if loading { ProgressView().tint(Color.roomInkSoft).padding(.bottom, 24) }
        }
        .scrollIndicators(.hidden)
    }

    /// The org's own Instagram: a square grid, 1pt gutters. Each post shows its date when opened.
    private func igSection(_ feed: BoutiqueInstagram) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("On Instagram · @\(feed.handle)")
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
                    .accessibilityLabel("Instagram photo" + (post.dateText.map { ", \($0)" } ?? ""))
                }
            }
            Divider().overlay(Color.roomHairline).padding(.top, 12)
        }
        .padding(.top, 14)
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

    /// A dish or a piece the shop shows without a photo.
    private func row(_ p: BoutiqueProduct) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(p.name).font(.avenir(15, .medium)).foregroundStyle(Color.roomInk)
                Spacer(minLength: 0)
                if let price = p.priceText { Text(price).font(.avenir(13, .semibold)).foregroundStyle(Color.roomInkSoft) }
            }
            if let d = p.description, !d.isEmpty {
                Text(d).font(.avenir(13)).foregroundStyle(Color.roomInkSoft).lineLimit(3)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .overlay(alignment: .bottom) { Divider().overlay(Color.roomHairline) }
        .contentShape(Rectangle())
    }

    private func pick(_ type: String?) {
        guard type != selectedType else { return }
        selectedType = type; products = []; page = 1; reachedEnd = false
        Task { await load(reset: true) }
    }
    private func load(reset: Bool) async {
        guard reset || (!loading && !reachedEnd) else { return }
        let type = selectedType
        loading = true; defer { if type == selectedType { loading = false } }
        var next = reset ? 1 : page + 1
        repeat {
            let answer = try? await BoutiqueService.shop(orgId: orgId, page: next, type: type)
            // Another section was picked while this one was on its way.
            guard type == selectedType else { return }
            guard let result = answer else {
                // A blank grid must not be the failure state (audit blocker #10).
                loadFailed = true
                return
            }
            loadFailed = false
            boutique = result.boutique; total = result.total
            if type == nil { everything = result.total; counted = result.counted }
            if types.isEmpty { types = result.types }
            if next == 1 { products = result.products; if let feed = result.instagram { ig = feed } } else { products += result.products }
            page = next; next += 1
            if result.products.isEmpty { reachedEnd = true }
            // Every page of a list adds rows to every section, so a list is read to its end before anyone scrolls.
        } while !hasPhotos && !reachedEnd
    }
}

// ─── Product detail — the only checkout is a human ───────────────────────────

struct BoutiqueProductDetail: View {
    let orgId: String
    let product: BoutiqueProduct
    let boutique: String
    /// Set when it opens from the Closet: the price is from that day.
    var savedAt: Date? = nil
    @ObservedObject private var closet = Closet.shared
    @Environment(\.dismiss) private var dismiss
    @State private var enquiring = false

    /// The exact item, at the price the guest sees.
    private var item: [String: String] {
        var item = InquiryForm.item(product.id, shop: orgId, price: product.price, currency: product.currency)
        item["guide_key"] = "product:\(product.id)"
        if let savedAt, item["price"] != nil { item["price_seen"] = IslandDay.key(savedAt) }
        return item
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let img = product.image, let u = URL(string: img) {
                    ZStack {
                        Color.white
                        CachedAsyncImage(url: u) { i in i.resizable().scaledToFit() } placeholder: { ProgressView().tint(Color.roomInkSoft) }
                    }
                    .frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(boutique.uppercased()).font(.avenir(10, .semibold)).kerning(1.2).foregroundStyle(Color.roomRed)
                    Text(product.name).font(.didot(24)).tracking(-0.2).foregroundStyle(Color.roomInk)
                    if let price = product.priceText {
                        Text(price).font(.avenir(15, .medium)).foregroundStyle(Color.roomInk)
                        if let savedAt {
                            Text("Price seen \(IslandDay.label(IslandDay.key(savedAt), "d MMMM yyyy"))")
                                .font(.avenir(12)).foregroundStyle(Color.roomInkSoft)
                        }
                    }
                }
                .padding(.trailing, product.image == nil ? 52 : 0)   // clear of the close button
                if let d = product.description, !d.isEmpty {
                    Text(d).font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)
                }
                if enquiring {
                    InquiryForm(subjectKind: "product", subject: "\(boutique) — \(product.name)", slug: orgId, page: 0, context: item,
                                label: product.image == nil ? "Your request" : "Size, colour, anything else")
                } else {
                    Button { Haptics.select(); enquiring = true } label: {
                        Text(product.image == nil ? "Ask about this" : "Ask about this piece").font(.avenir(15, .semibold)).foregroundStyle(Color.roomBackground)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Color.roomRed, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    let saved = closet.saved(product)
                    Button {
                        Haptics.commit()
                        if let saved { closet.remove(saved) } else { closet.saveProduct(product, boutique: boutique, orgId: orgId) }
                    } label: {
                        Label(saved == nil ? "Save to closet" : "Saved", systemImage: saved == nil ? "bookmark" : "bookmark.fill")
                            .font(.avenir(13, .medium)).foregroundStyle(Color.roomInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(saved == nil ? "Save to Closet" : "Remove from Closet")
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background(Color.roomBackground.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
                    .frame(width: 44, height: 44).background(.ultraThinMaterial, in: .circle)
            }
            .accessibilityLabel("Close")
            .padding(16)
        }
    }
}


// ─── The feed pager — full-bleed, native paging, one deliberate exit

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
                    .frame(width: 44, height: 44).background(.white.opacity(0.15), in: .circle)
            }
            .accessibilityLabel("Close")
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
                    if let link = post.permalink { PageLink("View on Instagram", link) }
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
