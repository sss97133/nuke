// NavSheets.swift — the two ways to leap across an issue without scrubbing.
//
//   ContentsSheet — the printed TOC IS the nav: the verified story spine as a
//     list of Didot titles + a page thumbnail; tap a story, the book turns to
//     its first spread.
//   PageGridSheet — every page at a glance; the current one lit; tap to jump.
//
// Both dismiss with a swipe-down (nothing is trapped) and both call back with a
// target page — the reader turns. They present as fullScreenCovers (the reader's
// one sheet channel belongs to the drawer), so they carry their own grabber +
// swipe-down instead of the system sheet chrome.

import SwiftUI

/// A grabber + swipe-down-to-dismiss wrapper. Presented as an in-hierarchy
/// overlay (not a system sheet/cover) so it can never conflict with the reader's
/// drawer sheet; `onClose` tears it down.
private struct Dismissible<Content: View>: View {
    let onClose: () -> Void
    @ViewBuilder var content: Content
    @State private var dy: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.roomInkFaint.opacity(0.5))
                .frame(width: 40, height: 5).padding(.top, 10).padding(.bottom, 4)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .background(Color.roomBackground.opacity(0.98))
        .ignoresSafeArea(edges: .bottom)
        .offset(y: max(0, dy))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { if $0.translation.height > 0 { dy = $0.translation.height } }
                .onEnded { if $0.translation.height > 120 || $0.predictedEndTranslation.height > 300 { Haptics.select(); onClose() }
                           else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dy = 0 } } }
        )
    }
}

// ─── Contents: the spine as the table of contents ───────────────────────────

struct ContentsSheet: View {
    @ObservedObject var model: ReaderModel
    let onJump: (Int) -> Void
    let onClose: () -> Void

    private var issue: MagazineService.Issue { model.issue }
    /// The spine rows worth listing as destinations — anything the reader would
    /// name (titled stories + editorial), in page order.
    private var entries: [MagazineService.Story] {
        model.stories.filter { ($0.title?.isEmpty == false) || $0.isEditorial }
    }

    var body: some View {
        Dismissible(onClose: onClose) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    if entries.isEmpty {
                        Text("Contents are unavailable for this issue. Use the page grid to jump to a spread.")
                            .font(.avenir(13)).foregroundStyle(Color.roomInkSoft)
                            .padding(.horizontal, 20).padding(.top, 8)
                    }
                    ForEach(entries) { s in
                        Button {
                            Haptics.select(); onJump(s.pageStart); onClose()
                        } label: { row(s) }
                        .buttonStyle(.plain)
                        Divider().overlay(Color.roomHairline).padding(.leading, 20)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow("Contents")
                Text(issue.brandName).font(.didot(30)).foregroundStyle(Color.roomInk)
            }
            Spacer()
            Button { onClose() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
            }
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 14)
    }

    private func row(_ s: MagazineService.Story) -> some View {
        HStack(spacing: 14) {
            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: s.pageStart, width: 180)) { img in
                img.resizable().scaledToFill()
            } placeholder: { Color.roomHairline }
            .frame(width: 52, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.roomHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 3) {
                Text(s.title?.isEmpty == false ? s.title! : s.kindLabel)
                    .font(.didot(19)).foregroundStyle(Color.roomInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(MagazineService.spreadLabel(s.pageStart, pageCount: issue.pageCount).replacingOccurrences(of: "pp. ", with: "pp. "))
                    .font(.avenir(10, .medium)).foregroundStyle(Color.roomInkFaint)
                if let by = s.credits.first {
                    Text("\(by.label) \(by.name)").font(.avenir(10)).foregroundStyle(Color.roomInkSoft)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

// ─── Grid: every page, the current one lit ──────────────────────────────────

struct PageGridSheet: View {
    @ObservedObject var model: ReaderModel
    let onJump: (Int) -> Void
    let onClose: () -> Void

    private var issue: MagazineService.Issue { model.issue }
    private let cols = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    var body: some View {
        Dismissible(onClose: onClose) {
            VStack(spacing: 0) {
                HStack {
                    Eyebrow("All pages")
                    Spacer()
                    Button { onClose() } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.roomInk)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(1...max(issue.pageCount, 1), id: \.self) { n in
                                Button { Haptics.select(); onJump(n); onClose() } label: { cell(n) }
                                    .buttonStyle(.plain).id(n)
                            }
                        }
                        .padding(16)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(model.page, anchor: .center) }
                }
            }
        }
    }

    private func cell(_ n: Int) -> some View {
        let current = model.spreadPages.contains(n)
        return VStack(spacing: 4) {
            CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 200)) { img in
                img.resizable().scaledToFit()
            } placeholder: { Color.roomHairline.aspectRatio(0.707, contentMode: .fit) }
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(current ? Color.roomRed : Color.roomHairline, lineWidth: current ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Text("\(n)").font(.didot(13)).monospacedDigit()
                .foregroundStyle(current ? Color.roomRed : Color.roomInkFaint)
        }
    }
}
