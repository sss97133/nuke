// MagazineShelfView.swift — the reading room shelf.
//
// The library the house carries: every owned L'Officiel issue as a cover,
// grouped by title. Tap a cover → the native reader. Covers are real page-1
// images from our own storage (the same self-hosted JPGs the web reader uses),
// sized through the render endpoint so the grid never decodes full-res prints.

import SwiftUI

struct MagazineShelfView: View {
    /// Optional deep target: open straight onto this issue + page. Lets a page
    /// thumbnail anywhere in the app land on the page it depicts rather than on
    /// the shelf — a control labelled "p. 6" has to arrive at p. 6.
    var openSlug: String? = nil
    var openPage: Int = 1

    @State private var issues: [MagazineService.Issue] = []
    @State private var loadError: String?
    @State private var reading: MagazineService.Issue?
    @State private var readingPage = 1
    @State private var showCloset = false
    @State private var showHouse = false
    @StateObject private var closet = Closet.shared
    // The room had NO exit — a fullScreenCover with the nav bar hidden and no
    // dismiss anywhere (nav audit 2026-07-18, trap #1: force-quit required).
    @Environment(\.dismiss) private var dismiss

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
            // The brand word NEVER breaks (audit blocker #25: three chips
            // crammed beside Didot-40 wrapped it "L'Offici / el"). Title owns
            // its line; the chips live on their own row beneath.
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow("The reading room")
                        Text("L’Officiel").font(.didot(40)).foregroundStyle(Color.roomInk)
                            .lineLimit(1).layoutPriority(1)
                    }
                    Spacer()
                    // The way back to the island — a cover has no other exit.
                    Button { Haptics.select(); dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.roomInk)
                            .padding(9)
                            .overlay(Circle().stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close the reading room")
                }
                HStack(spacing: 8) {
                    // The publisher's own profile — the magazine drills to its
                    // house like any other entity (org-profile doctrine).
                    Button { Haptics.select(); showHouse = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "building.columns").font(.system(size: 12))
                            Text("The house").font(.avenir(11, .semibold))
                        }
                        .foregroundStyle(Color.roomInk)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .overlay(Capsule().stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    Button { Haptics.select(); showCloset = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.grid.2x2").font(.system(size: 12))
                            Text("Closet").font(.avenir(11, .semibold))
                            if closet.count > 0 {
                                Text("\(closet.count)").font(.avenir(10, .semibold)).monospacedDigit()
                                    .foregroundStyle(Color.roomRed)
                            }
                        }
                        .foregroundStyle(Color.roomInk)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .overlay(Capsule().stroke(Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 4)
            // On the header block, not the ScrollView — it already owns a sheet
            // (the two-`.sheet`-one-view pitfall).
            .sheet(isPresented: $showHouse) {
                DossierSheet(pin: .bare(orgId: Config.houseOrgId, name: Config.houseOrgName))
            }

            if issues.isEmpty && loadError == nil {
                ProgressView("Opening the reading room…")
                    .font(.avenir(13)).tint(Color.roomInkSoft)
                    .frame(maxWidth: .infinity, minHeight: 320)
            }
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(sections, id: \.brand) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.brand)
                            .font(.didot(22)).foregroundStyle(Color.roomInk)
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
                Text(loadError).font(.avenir(12)).foregroundStyle(Color.roomRed).padding()
            }
        }
        .background(Color.roomBackground.ignoresSafeArea())
        .onChange(of: issues.count) { _, n in
            guard n > 0, let slug = openSlug, reading == nil,
                  let target = issues.first(where: { $0.slug == slug }) else { return }
            readingPage = openPage
            reading = target
        }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $reading) { issue in
            ReaderView(issue: issue, initialPage: readingPage)
        }
        .sheet(isPresented: $showCloset) {
            ClosetSheet(
                onOpen: { slug, page in
                    showCloset = false
                    if let match = issues.first(where: { $0.slug == slug }) { readingPage = page; reading = match }
                },
                onClose: { showCloset = false })
            .presentationBackground(.ultraThinMaterial)
        }
        .task {
            do { issues = try await MagazineService.issues() }
            catch { loadError = "Could not open the library — \(error.localizedDescription)" }
            #if DEBUG
            // Screenshot loop: drop straight into the reader on the first book.
            if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader",
               let first = issues.first { reading = first }
            #endif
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
                    Rectangle().fill(Color.roomHairline).overlay(ProgressView().tint(Color.roomInkSoft))
                }
                .aspectRatio(0.707, contentMode: .fit)   // A-series print trim
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.roomHairline))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 4)

                Text(issue.title)
                    .font(.didot(16)).foregroundStyle(Color.roomInk)
                    .lineLimit(1)
                Text([issue.caption, "\(issue.pageCount)p"].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.avenir(10)).foregroundStyle(Color.roomInkSoft)
            }
        }
        .buttonStyle(.plain)
    }
}
