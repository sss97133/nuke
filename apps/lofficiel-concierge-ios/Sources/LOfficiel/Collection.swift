// Collection.swift — everything a guest has saved, what it comes to, and one request for all of it.
// The house is asked, never a shop. Nothing is ordered, held or paid for here.

import SwiftUI

/// A piece as a card: the photograph, the shop, the name, the price, and the bookmark that collects it.
struct PieceCard: View {
    let picture: URL?
    let shop: String?
    let name: String
    /// Nil when no price can be given today.
    let price: String?
    var fallback = "Price on request"
    let saved: Bool
    let id: String
    let open: () -> Void
    let toggle: () -> Void

    var body: some View {
        Button { Haptics.select(); open() } label: {
            VStack(alignment: .leading, spacing: 5) {
                Color.white.aspectRatio(0.8, contentMode: .fit).overlay {
                    if let picture {
                        CachedAsyncImage(url: picture.shown(180)) { $0.resizable().scaledToFit() } placeholder: { Color.roomHairline.opacity(0.4) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline))
                if let shop { Text(shop).font(.avenir(11)).foregroundStyle(Color.roomInkSoft).lineLimit(1).padding(.top, 2) }
                Text(name).font(.avenir(13, .medium)).foregroundStyle(Color.roomInk).lineLimit(2).multilineTextAlignment(.leading)
                Text(price ?? fallback).font(.avenir(13, price == nil ? .regular : .semibold))
                    .foregroundStyle(price == nil ? Color.roomInkSoft : Color.roomInk).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, shop, price ?? fallback].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("piece.card." + id)
        // Beside the card's own button, not inside it: each has its own tap.
        .overlay(alignment: .topTrailing) {
            Button { Haptics.commit(); toggle() } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(saved ? Color.lofficielRed : Color.black.opacity(0.65))
                    // A plain white disc, so it shows on a dark photograph too.
                    .frame(width: 30, height: 30).background(Color.white.opacity(0.9), in: .circle)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((saved ? "Remove from your collection: " : "Add to your collection: ") + name)
            .accessibilityIdentifier("piece.save." + id)
        }
    }

    static let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14, alignment: .top)]
}

/// A shop's piece to open on its own page.
struct OpenPiece: Identifiable {
    let orgId: String
    let shop: String
    let product: BoutiqueProduct
    var id: String { product.id }
}

// ─── Found by words, in every shop ───────────────────────────────────────────

/// The pieces a guest's words find across the island's shops.
///
/// The page that is searched owns this and runs it, not the row that draws it: a row with nothing to
/// draw yet takes no space in a lazy list, which may then drop it, and its search with it.
@MainActor @Observable final class PieceSearch {
    struct Lookup: Equatable { let term: String; let attempt: Int }
    private(set) var pieces: [ShelfPiece] = []
    /// How many were found, or nil while nobody knows yet.
    private(set) var found: Int?
    private(set) var failed = false
    var all = false
    var attempt = 0

    func run(_ term: String) async {
        pieces = []; all = false; failed = false; found = nil
        guard term.count >= 3 else { found = 0; return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            let rows = try await ShelfPiece.search(term)
            try Task.checkCancellation()
            pieces = rows; found = rows.first?.found ?? 0
        } catch { if !Task.isCancelled { failed = true; found = 0 } }
    }
}

extension View {
    /// Keeps a piece search on the words being typed.
    func searchesPieces(_ search: PieceSearch, term: String) -> some View {
        task(id: PieceSearch.Lookup(term: term, attempt: search.attempt)) { await search.run(term) }
    }
}

/// What the search found: one row first, so what follows it on the page stays in sight.
struct PieceMatches: View {
    let search: PieceSearch
    @ObservedObject private var closet = Closet.shared
    @State private var opened: OpenPiece?

    var body: some View {
        let pieces = search.pieces
        VStack(alignment: .leading, spacing: 0) {
            if !pieces.isEmpty {
                Eyebrow("Pieces in the shops").padding(.top, 14).accessibilityAddTraits(.isHeader)
                Text(count).font(.footnote).foregroundStyle(.secondary).padding(.top, 4).padding(.bottom, 12)
                    .accessibilityIdentifier("pieces.count")
                LazyVGrid(columns: PieceCard.columns, alignment: .leading, spacing: 18) {
                    ForEach(search.all ? pieces : Array(pieces.prefix(2))) { piece in
                        PieceCard(picture: piece.image.flatMap(URL.init(string:)), shop: piece.shop, name: piece.name,
                                  price: piece.product.priceText, saved: closet.holds(piece.product), id: piece.product.id,
                                  open: { opened = OpenPiece(orgId: piece.org_id.uuidString.lowercased(), shop: piece.shop ?? "", product: piece.product) },
                                  toggle: { closet.toggle(piece.product, boutique: piece.shop ?? "", shopID: piece.org_id.uuidString) })
                    }
                }
                if !search.all && pieces.count > 2 { wayOn("Show more pieces", id: "pieces.more") { search.all = true } }
                Divider().padding(.top, 14)
            } else if search.failed {
                Text("The shops couldn’t be searched.").font(.subheadline).padding(.top, 14)
                wayOn("Try again", id: "pieces.retry") { search.attempt += 1 }
            }
        }
        .sheet(item: $opened) { BoutiqueProductDetail(orgId: $0.orgId, product: $0.product, boutique: $0.shop).presentationDetents([.large]).closesOnMove() }
    }

    private var count: String {
        let n = search.found ?? search.pieces.count
        if n == 1 { return "1 piece" }
        return n > search.pieces.count ? "\(n.formatted()) pieces. The first \(search.pieces.count), from each shop in turn." : "\(n) pieces"
    }
}

// ─── The way in, on Plans ────────────────────────────────────────────────────

struct CollectionRow: View {
    let open: () -> Void
    let browse: () -> Void
    @ObservedObject private var closet = Closet.shared
    @State private var rates = ExchangeRates.shared

    var body: some View {
        Button { closet.items.isEmpty ? browse() : open() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your collection").font(.didot(25))
                        Text(line).foregroundStyle(.secondary).font(.subheadline).monospacedDigit()
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                if !closet.items.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(closet.items.prefix(4)) { item in
                            Color.white.aspectRatio(0.8, contentMode: .fit).overlay {
                                CachedAsyncImage(url: item.picture?.shown(90)) { $0.resizable().scaledToFit() } placeholder: { Color.roomHairline.opacity(0.4) }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.roomHairline))
                        }
                        ForEach(0..<max(0, 4 - closet.count), id: \.self) { _ in Color.clear.aspectRatio(0.8, contentMode: .fit) }
                    }.accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(21).accessibilityIdentifier("plans.collection")
        .task(id: closet.count) { await rates.refresh(); await closet.refresh() }
    }

    private var line: String {
        guard !closet.items.isEmpty else { return "Save pieces from the shops and the magazine" }
        let n = closet.count == 1 ? "1 piece" : "\(closet.count) pieces"
        return [n, CollectionCost(closet.items).total].compactMap { $0 }.joined(separator: " · ")
    }
}

extension ClosetItem {
    /// The shop's photograph, or the page the piece was printed on.
    var picture: URL? {
        if let imageURL { return URL(string: imageURL) }
        return slug.isEmpty ? nil : MagazineService.pageRenderURL(slug: slug, page: page, width: 420)
    }
    var source: String? { slug.isEmpty ? brand : [brand, "\(issueTitle), p. \(page)"].compactMap { $0 }.joined(separator: " · ") }
}

// ─── The collection ──────────────────────────────────────────────────────────

struct CollectionPage: View {
    @ObservedObject private var closet = Closet.shared
    @State private var rates = ExchangeRates.shared
    @State private var asking = false
    @State private var opened: OpenPiece?
    @State private var reading: Spread?
    @State private var noIssue = false

    private struct Spread: Identifiable { let issue: MagazineService.Issue; let page: Int; var id: String { issue.slug + "#\(page)" } }

    var body: some View {
        let cost = CollectionCost(closet.items)
        ScrollView {
            if closet.items.isEmpty {
                ContentUnavailableView("Nothing collected yet", systemImage: "bookmark",
                                       description: Text("Tap the bookmark on a piece in a shop or in the magazine. It’s kept here with its price."))
                    .padding(.top, 60).accessibilityIdentifier("collection.empty")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(closet.count == 1 ? "1 piece" : "\(closet.count) pieces").font(.subheadline).foregroundStyle(.secondary)
                    Text(cost.total ?? "Price on request").font(.didot(34, relativeTo: .largeTitle)).monospacedDigit()
                        .contentTransition(.numericText()).accessibilityIdentifier("collection.total")
                    ForEach(cost.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    if closet.stale { Text("The prices couldn’t be read again just now.").font(.footnote).foregroundStyle(.secondary) }
                    if noIssue { Text("That page couldn’t be opened. Check your connection.").font(.footnote).foregroundStyle(Color.roomRed) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14).padding(.bottom, 20)
                LazyVGrid(columns: PieceCard.columns, alignment: .leading, spacing: 20) {
                    ForEach(closet.items) { item in
                        PieceCard(picture: item.picture, shop: item.source, name: item.product, price: item.priceText,
                                  fallback: item.gone == true ? "No longer shown" : "Price on request", saved: true, id: item.id,
                                  open: { open(item) }, toggle: { withAnimation { closet.remove(item) } })
                    }
                }.padding(.bottom, 24)
            }
        }
        .contentMargins(.horizontal, Edition.margin, for: .scrollContent)
        .background(Color.roomBackground).navigationTitle("Your collection").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if closet.items.contains(where: { $0.gone != true }) {
                HouseButton(title: "Request these pieces") { Haptics.press(); asking = true }
                    .padding(.horizontal, Edition.margin).padding(.bottom, 10).accessibilityIdentifier("collection.request")
            }
        }
        .refreshable { await rates.refresh(); await closet.refresh() }
        .task { await rates.refresh(); await closet.refresh() }
        .sheet(isPresented: $asking) { NavigationStack { CollectionRequest() }.closesOnMove() }
        .sheet(item: $opened) { BoutiqueProductDetail(orgId: $0.orgId, product: $0.product, boutique: $0.shop).presentationDetents([.large]).closesOnMove() }
        .fullScreenCover(item: $reading) { ReaderView(issue: $0.issue, initialPage: $0.page, shelf: [$0.issue], exactPage: true).closesOnMove() }
    }

    private func open(_ item: ClosetItem) {
        if let piece = item.pieceID {
            // An earlier version kept no shop. The shelf names it as soon as it answers.
            guard let shop = item.shopID else { Task { await closet.refresh() }; return }
            opened = OpenPiece(orgId: shop, shop: item.brand ?? "", product: BoutiqueProduct(
                id: piece.uuidString.lowercased(), name: item.product, description: nil, price: item.price, currency: item.currency,
                image: item.imageURL, type: nil, colors: [], per: item.per))
            return
        }
        Task {
            noIssue = false
            guard let issue = try? await MagazineService.issues().first(where: { $0.slug == item.slug }) else { noIssue = true; return }
            reading = Spread(issue: issue, page: item.page)
        }
    }
}

// ─── One request for all of it ───────────────────────────────────────────────

/// What the house reads: the count and the sum first, then every piece.
@MainActor struct CollectionAsk {
    /// More than this would not fit in one request.
    static let most = 40
    let items: [ClosetItem]
    let note: String
    let cost: CollectionCost

    var subject: String {
        [items.count == 1 ? "1 piece" : "\(items.count) pieces", cost.total].compactMap { $0 }.joined(separator: " · ")
    }
    /// The house's email shows only the first 120 characters.
    var message: String {
        var text = subject + (note.isEmpty ? "" : "\n" + note)
        for (n, item) in items.enumerated() {
            let line = "\n\(n + 1). " + [String(item.product.prefix(60)), item.source.map { String($0.prefix(50)) }, item.priceText ?? "price on request"]
                .compactMap { $0 }.joined(separator: ", ")
            // Every piece is in the request itself; the words stop where the house's page would cut them.
            if text.count + line.count > 1950 { text += "\nand \(items.count - n) more"; break }
            text += line
        }
        return text
    }
    private func list(_ letters: Int) -> String? {
        struct Piece: Encodable { let id, name, shop, issue, page, price, currency, per, read: String? }
        let pieces = items.map { item in
            let priced = item.priceText != nil, known = item.pieceID != nil
            let name = known ? letters : max(letters, 30)
            return Piece(id: item.pieceID?.uuidString.lowercased(), name: name == 0 ? nil : String(item.product.prefix(name)),
                         shop: letters == 0 && known ? nil : item.brand.map { String($0.prefix(30)) },
                         issue: item.slug.isEmpty ? nil : item.slug, page: item.slug.isEmpty ? nil : String(item.page),
                         price: priced ? item.price.map { String($0) } : nil, currency: priced ? item.currency : nil,
                         per: priced ? item.per : nil, read: priced ? item.readAt.map { IslandDay.key($0) } : nil)
        }
        return (try? JSONEncoder().encode(pieces)).flatMap { String(data: $0, encoding: .utf8) }
    }
    var context: [String: String] {
        var context = ["unit": "collection", "count": String(items.count)]
        if cost.added > 0 { context["total_eur"] = String(Int(cost.euros.rounded())) }
        if cost.converted > 0, let day = ExchangeRates.shared.day { context["rate_day"] = day }
        if !note.isEmpty { context["note"] = note }
        // The database takes 8 KB in all. A long list gives up names first: a shop's piece is known by its id.
        for letters in [60, 30, 0] {
            context["pieces"] = list(letters)
            if let size = try? JSONEncoder().encode(context).count, size < 7600 { break }
        }
        return context
    }
}

private struct CollectionRequest: View {
    @ObservedObject private var closet = Closet.shared
    @State private var left: Set<String> = []
    @State private var note = ""
    @State private var sending = false
    @State private var sent: UUID?
    @State private var store = RequestStore.shared
    @Environment(\.dismiss) private var dismiss

    private var offered: [ClosetItem] { closet.items.filter { $0.gone != true } }

    var body: some View {
        let chosen = offered.filter { !left.contains($0.id) }
        let ask = CollectionAsk(items: chosen, note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)), cost: CollectionCost(chosen))
        Form {
            if let asked = store.requests.first(where: { $0.id == sent }) {
                Section { RequestSummary(request: asked) }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ask.cost.total ?? "Price on request").font(.didot(26, relativeTo: .title2)).monospacedDigit()
                        ForEach(ask.cost.notes, id: \.self) { Text($0).font(.avenir(13)).foregroundStyle(Color.roomInkSoft) }
                    }
                    TextField("Sizes, colours, when you need it", text: $note, axis: .vertical).lineLimit(1...5)
                        .accessibilityIdentifier("collection.note")
                } footer: {
                    Text(store.gateLine == nil ? "The house checks each piece and answers in Plans, under Requests, on this phone. Nothing is ordered, held or paid for." : store.promise)
                        .font(.avenir(13)).accessibilityIdentifier("collection.promise")
                }
                Section {
                    HouseButton(title: store.sendLabel, busy: sending) { send(ask) }
                        .disabled(sending || chosen.isEmpty || chosen.count > CollectionAsk.most)
                        .accessibilityIdentifier("collection.send")
                    if chosen.count > CollectionAsk.most { Text("Choose up to \(CollectionAsk.most) pieces for one request.").font(.avenir(13)) }
                }.houseRow()
                Section("Pieces") {
                    ForEach(offered) { item in
                        Toggle(isOn: Binding(get: { !left.contains(item.id) }, set: { if $0 { left.remove(item.id) } else { left.insert(item.id) } })) {
                            HStack(spacing: 12) {
                                Color.white.frame(width: 40, height: 50).overlay {
                                    CachedAsyncImage(url: item.picture?.shown(50)) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                                }.clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.product).lineLimit(2)
                                    Text(item.priceText ?? "Price on request").font(.avenir(13)).foregroundStyle(Color.roomInkSoft).monospacedDigit()
                                }
                            }
                        }.tint(.roomRed)
                    }
                }
            }
        }
        .houseForm()
        .font(.avenir(15)).tint(.roomRed)
        .navigationTitle("Ask the house").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("collection.close") } }
        .task { await store.watchHouse() }
    }

    private func send(_ ask: CollectionAsk) {
        guard !sending, sent == nil else { return }
        sending = true
        Task {
            sent = await store.commit(kind: "collection", subject: ask.subject, context: ask.context, message: ask.message, saving: store.saves).id
            sending = false
        }
    }
}
