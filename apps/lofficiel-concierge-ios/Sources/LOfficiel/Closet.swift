// Closet.swift — the collection. The first gamification atom: a saved piece
// really goes somewhere. Local-first (persisted to UserDefaults as JSON), a
// visual collection you can return to — the spread it came from is one tap away.
// No badges/streaks yet; collection first.

import SwiftUI

struct ClosetItem: Identifiable, Codable, Hashable {
    var id: String                 // stable: slug#page#brand#product (or boutique#product)
    var product: String
    var brand: String?
    var slug: String               // "" for a boutique product (no source spread)
    var issueTitle: String
    var page: Int
    var savedAt: Date
    var imageURL: String? = nil    // boutique product packshot, when saved from the store
}

@MainActor
final class Closet: ObservableObject {
    static let shared = Closet()
    @Published private(set) var items: [ClosetItem] = []
    private let key = "lofficiel.closet.v1"

    private init() { load() }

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
    func saveProduct(_ p: BoutiqueProduct, boutique: String) {
        let id = "shop#\(p.id)".lowercased()
        guard !items.contains(where: { $0.id == id }) else { return }
        items.insert(ClosetItem(id: id, product: p.name, brand: boutique, slug: "", issueTitle: boutique,
                                page: 0, savedAt: .now, imageURL: p.image), at: 0)
        persist()
    }
    func remove(_ item: ClosetItem) { items.removeAll { $0.id == item.id }; persist() }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }
    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ClosetItem].self, from: data) else { return }
        items = decoded
    }
}

// ─── The closet surface — a visual collection ────────────────────────────────

struct ClosetSheet: View {
    @ObservedObject private var closet = Closet.shared
    /// Return to the spread a piece came from (slug, page).
    let onOpen: (String, Int) -> Void
    let onClose: () -> Void

    private let cols = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)]

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.roomInkFaint.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 10).padding(.bottom, 6)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow("The closet")
                    Text("Your collection").font(.didot(30)).foregroundStyle(Color.roomInk)
                }
                Spacer()
                Text("\(closet.count)").font(.didot(24)).monospacedDigit().foregroundStyle(Color.roomInkFaint)
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
                }
                .padding(.leading, 12)
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
            Divider().overlay(Color.roomHairline)

            if closet.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 28)).foregroundStyle(Color.roomInkFaint)
                    Text("Nothing saved yet.").font(.avenir(14)).foregroundStyle(Color.roomInkSoft)
                    Text("Tap Save on a piece — it lands here.").font(.avenir(11)).foregroundStyle(Color.roomInkFaint)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 18) {
                        ForEach(closet.items) { item in card(item) }
                    }
                    .padding(20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.roomBackground.ignoresSafeArea())
    }

    private func card(_ item: ClosetItem) -> some View {
        Button { Haptics.select(); if !item.slug.isEmpty { onOpen(item.slug, item.page) } } label: {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let img = item.imageURL, let u = URL(string: img) {   // boutique product
                        ZStack { Color.white; CachedAsyncImage(url: u) { i in i.resizable().scaledToFit() } placeholder: { ProgressView().tint(Color.roomInkSoft) } }
                    } else {                                                  // magazine piece → source spread
                        CachedAsyncImage(url: MagazineService.pageRenderURL(slug: item.slug, page: item.page, width: 420)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.roomHairline.overlay(ProgressView().tint(Color.roomInkSoft)) }
                    }
                }
                .aspectRatio(0.707, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline))
                VStack(alignment: .leading, spacing: 2) {
                    if let b = item.brand {
                        Text(b.uppercased()).font(.avenir(9, .semibold)).kerning(1).foregroundStyle(Color.roomRed)
                    }
                    Text(item.product).font(.didot(15)).foregroundStyle(Color.roomInk).lineLimit(2)
                    Text(item.page > 0 ? "\(item.issueTitle) · p. \(item.page)" : item.issueTitle)
                        .font(.avenir(9)).foregroundStyle(Color.roomInkFaint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button(role: .destructive) { closet.remove(item) } label: { Label("Remove", systemImage: "trash") } }
    }
}
