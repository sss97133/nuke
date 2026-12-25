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
    /// The list the Magazine tab already has, shown until a fresh one arrives.
    var saved: [MagazineService.Issue] = []

    @State private var issues: [MagazineService.Issue] = []
    @State private var loadFailed = false
    @State private var reading: MagazineService.Issue?
    @State private var readingPage = 1
    @State private var showCloset = false
    @StateObject private var closet = Closet.shared
    // The room had NO exit — a fullScreenCover with the nav bar hidden and no
    // dismiss anywhere (nav audit 2026-07-18, trap #1: force-quit required).
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 16, alignment: .topLeading)]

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
                            .frame(width: 44, height: 44, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close the reading room")
                }
                HStack(spacing: 8) {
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
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 4)

            if loadFailed && issues.isEmpty {
                ContentUnavailableView {
                    Label { Text("Couldn’t load the issues").font(.didot(24)) } icon: { Image(systemName: "book") }
                } actions: {
                    Button { Task { await load() } } label: { Text("Try again").font(.avenir(15, .medium)) }
                        .buttonStyle(.glass)
                }
                .frame(minHeight: 320)
            } else if loadFailed {
                HStack {
                    Text("Showing the saved catalogue").foregroundStyle(Color.roomInkSoft)
                        .accessibilityIdentifier("shelf.saved")
                    Spacer()
                    Button("Try again") { Task { await load() } }
                        .foregroundStyle(Color.roomInk)
                        .frame(minHeight: 44).contentShape(Rectangle())
                        .accessibilityIdentifier("shelf.retry")
                }
                .font(.avenir(13)).buttonStyle(.plain).padding(.horizontal)
            } else if issues.isEmpty {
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
            ReaderView(issue:issue,initialPage:readingPage,shelf:issues)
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
            if issues.isEmpty { issues = saved }
            await load()
            #if DEBUG
            // Screenshot loop: drop straight into the reader on the first book.
            if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SCREEN"] == "reader",
               let first = issues.first { reading = first }
            #endif
        }
    }

    private func load() async {
        loadFailed = false
        let shelf = try? await MagazineService.issues()
        guard !Task.isCancelled else { return }
        if let shelf, !shelf.isEmpty { issues = shelf }
        loadFailed = shelf?.isEmpty ?? true
    }

    @ViewBuilder
    private func cover(_ issue: MagazineService.Issue) -> some View {
        Button {
            Haptics.press()
            readingPage = 1
            reading = issue
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                PrintedCoverImage(issue:issue)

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
