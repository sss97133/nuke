// MagazineShelfView.swift — the reading room shelf.
//
// The library the house carries: every owned L'Officiel issue as a cover,
// grouped by title. Tap a cover → the native reader. Covers are real page-1
// images from our own storage (the same self-hosted JPGs the web reader uses),
// sized through the render endpoint so the grid never decodes full-res prints.

import SwiftUI

struct MagazineShelfView: View {
    @State private var issues: [MagazineService.Issue] = []
    @State private var loadError: String?
    @State private var reading: MagazineService.Issue?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 16)]

    /// Group by library brand, brands in a stable house order.
    private var sections: [(brand: String, issues: [MagazineService.Issue])] {
        let groups = Dictionary(grouping: issues, by: \.brandName)
        let order = ["L'Officiel St Barth", "L'Officiel Riviera"]
        return groups.keys
            .sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
            .map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            if issues.isEmpty && loadError == nil {
                ProgressView("Opening the reading room…")
                    .frame(maxWidth: .infinity, minHeight: 320)
            }
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(sections, id: \.brand) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.brand)
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 4)
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(section.issues) { issue in
                                cover(issue)
                            }
                        }
                    }
                }
            }
            .padding()
            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.red).padding()
            }
        }
        .navigationTitle("Reading Room")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $reading) { issue in
            ReaderView(issue: issue)
        }
        .task {
            do { issues = try await MagazineService.issues() }
            catch { loadError = "Could not open the library — \(error.localizedDescription)" }
        }
    }

    @ViewBuilder
    private func cover(_ issue: MagazineService.Issue) -> some View {
        Button {
            Haptics.press()
            reading = issue
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                CachedAsyncImage(
                    url: MagazineService.pageRenderURL(slug: issue.slug, page: 1, width: 420)
                ) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(Color(.secondarySystemBackground))
                        .overlay(ProgressView())
                }
                .aspectRatio(0.707, contentMode: .fit)   // A-series print trim
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.08)))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 4)

                Text(issue.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(issue.caption)
                    Text("· \(issue.pageCount)p")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
