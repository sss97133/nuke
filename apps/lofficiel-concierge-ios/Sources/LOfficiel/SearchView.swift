// SearchView.swift — search the island you carry.
//
// Text search over the downloaded directory: names, categories, and every
// menu item / product — all on-device, no signal. A hit on a dish surfaces
// its restaurant; tapping opens the dossier (which is itself offline-first).
// This is what turns the carried snapshot into a directory you actually use
// when you're standing in Gustavia with one bar of signal.

import SwiftUI

struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [IslandStore.SearchHit] = []
    @State private var selected: ConciergeService.MapPin?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if !IslandStore.shared.isDownloaded {
                    ContentUnavailableView {
                        Label("The island isn't carried yet", systemImage: "arrow.down.circle")
                    } description: {
                        Text("Download the directory from the map to search offline.")
                    }
                } else if query.count >= 2 && hits.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(hits) { hit in
                        Button {
                            Haptics.touch()
                            selected = ConciergeService.MapPin(
                                org_id: hit.id, name: hit.name, concierge_category: hit.category,
                                relevance_tier: 3, phone: nil, lead_image: hit.lead_image,
                                lat: hit.lat, lon: hit.lon, featured: hit.featured,
                                featured_page: nil, precision: "address")
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(IslandMapView.color(for: hit.category))
                                    .frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ConciergeService.MapPin.displayName(hit.name)).font(.body)
                                    if let item = hit.matchedProduct {
                                        Text("has \(item)").font(.caption).foregroundStyle(Color.lofficielGold)
                                    } else {
                                        Text(hit.category.replacingOccurrences(of: "_", with: " "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if hit.featured {
                                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(Color.lofficielGold)
                                }
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.05))
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Search the island")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Restaurant, boutique, a dish…")
            .onChange(of: query) { _, q in hits = IslandStore.shared.search(q) }
            .sheet(item: $selected) { pin in
                DossierSheet(pin: pin).presentationDetents([.large, .medium])
            }
        }
    }
}
