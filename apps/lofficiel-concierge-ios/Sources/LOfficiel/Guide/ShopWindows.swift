// ShopWindows.swift — the island's shops as a street of windows: one photograph from each catalogue.
// The photographs come with v_island_shelf. A shop without one keeps its row in the list below.

import SwiftUI

struct ShopWindows: View {
    let shops: [IslandPlace]
    @State private var open: Window?

    private struct Window: Identifiable {
        let id: String
        let title: String
        let shelf: Shelves.Catalogue
        let photo: URL
    }

    /// The fullest shops first.
    private var windows: [Window] {
        shops.compactMap { shop -> Window? in
            guard let shelf = Shelves.shared.shelf(shop.org_id), !shelf.isMenu, let photo = shelf.photos.first else { return nil }
            return Window(id: shop.id, title: shop.title, shelf: shelf, photo: photo)
        }.sorted { a, b in
            let n = a.shelf.pieces ?? 0, m = b.shelf.pieces ?? 0
            return n == m ? a.title < b.title : n > m
        }
    }

    /// Brands with a shelf and no shop on the map: nothing else in Shopping leads to them.
    private var brands: [Window] {
        Shelves.shared.brands.compactMap { brand -> Window? in
            guard let photo = brand.shelf.photos.first else { return nil }
            return Window(id: brand.shelf.id, title: brand.name, shelf: brand.shelf, photo: photo)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            strip("Shop windows", windows)
            strip("From the brands’ web shops", brands)
        }
        .sheet(item: $open) { window in
            BoutiqueSheet(orgId: window.shelf.id, fallbackName: window.title) { open = nil }
                .presentationDetents([.large]).closesOnMove()
        }
    }

    @ViewBuilder private func strip(_ title: String, _ windows: [Window]) -> some View {
        if windows.count > 1 {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(title)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(windows) { window in
                            Button { open = window } label: { face(window) }
                                .buttonStyle(.plain)
                                .containerRelativeFrame(.horizontal, count: 7, span: 3, spacing: 12)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(window.title)
                                .accessibilityValue(window.shelf.pieces.map { "\($0.formatted()) pieces" } ?? "")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityIdentifier("window." + window.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, Edition.margin, for: .scrollContent)
                .padding(.horizontal, -Edition.margin)
            }
            .padding(.top, 22)
        }
    }

    private func face(_ window: Window) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.white.aspectRatio(0.72, contentMode: .fit).overlay {
                CachedAsyncImage(url: window.photo.shown(150)) { $0.resizable().scaledToFill() } placeholder: { Color.roomHairline }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline))
            Text(window.title).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
        }
        .contentShape(Rectangle())
    }
}
