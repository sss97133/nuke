// ZoomableSpread.swift — the bound spread as the reading atom.
//
// The reader renders the SPREAD, never a lone page: the cover stands alone,
// then facing pairs (2|3, 4|5…). It fits to the stage so the whole spread is
// glanceable, and you PINCH to zoom into a page to actually read it (pan while
// zoomed). A single firm tap at rest lassos the subject under the finger with
// Apple Vision and reveals its data — the hero interaction, preserved.
//
// Pure SwiftUI so it reads like the rest of the app. The one subtlety is
// gesture arbitration: the pan is a high-priority gesture ONLY while zoomed, so
// at rest the parent pager still turns spreads and the drawer still opens.

import SwiftUI

struct ZoomableSpread: View {
    let issue: MagazineService.Issue
    let pages: [Int]                 // one page (cover/last) or a facing pair
    @ObservedObject var lift: SubjectLiftEngine
    @Binding var lifted: SubjectLiftEngine.Subject?
    @Binding var liftedPage: Int?
    /// True whenever this spread is magnified — the reader hides chrome and the
    /// pager stops stealing horizontal drags.
    @Binding var zoomed: Bool
    var onLift: (_ page: Int, _ subject: SubjectLiftEngine.Subject?) -> Void
    /// Pinch-OUT at min zoom ascends one ladder rung (page → spread).
    var onAscend: () -> Void = {}

    private let maxZoom: CGFloat = 4
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var dragTranslation: CGSize = .zero
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let liveScale = clampedScale(scale * pinch)
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { n in
                    pageCell(n, stage: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(liveScale, anchor: .center)
            .offset(clampedOffset(for: liveScale, in: geo.size,
                                  proposed: CGSize(width: offset.width + dragTranslation.width,
                                                   height: offset.height + dragTranslation.height)))
            .gesture(magnify(in: geo.size))
            .highPriorityGesture(pan(in: geo.size), including: scale > 1 ? .all : .subviews)
            .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.85), value: scale)
        }
        .clipped()
        .onChange(of: pages) { _, _ in resetZoom() }
    }

    // ─── A single page: image + Vision lift overlay + the lasso tap ──────────

    @ViewBuilder
    private func pageCell(_ n: Int, stage: CGSize) -> some View {
        GeometryReader { geo in
            let rect = fittedRect(in: geo.size)
            ZStack {
                CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 1400)) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    // The stage must never sit black while the full page paints.
                    // A tiny (fast-loading) render of the SAME page, blurred, is
                    // the page's own colour field — it fills instantly, then the
                    // sharp image lands over it.
                    CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 96)) { low in
                        low.resizable().scaledToFit().blur(radius: 14).opacity(0.9)
                    } placeholder: {
                        Color.roomBackground.overlay(ProgressView().tint(Color.roomInkSoft))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if lifted != nil && liftedPage == n {
                    SubjectLiftOverlay(analysis: lift.analysis(for: n), lifted: lifted, pageRect: rect)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { v in
                    guard scale <= 1.01, rect.contains(v.location) else { return }
                    let p = CGPoint(x: (v.location.x - rect.minX) / rect.width,
                                    y: (v.location.y - rect.minY) / rect.height)
                    let subject = lift.subject(for: n, at: p)
                    onLift(n, subject)
                }
            )
            .task(id: n) { await primeLift(page: n) }
        }
    }

    // ─── Gestures ────────────────────────────────────────────────────────────

    private func magnify(in stage: CGSize) -> some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in
                // Pinch-OUT while already at the page's min zoom = ascend a rung.
                if scale <= 1.01 && value < 0.82 { resetZoom(); onAscend(); return }
                scale = clampedScale(scale * value)
                if scale <= 1.01 { resetZoom() }
                syncZoomedFlag()
            }
    }

    private func pan(in stage: CGSize) -> some Gesture {
        DragGesture()
            .updating($dragTranslation) { value, state, _ in
                guard scale > 1 else { return }
                state = value.translation
            }
            .onEnded { value in
                guard scale > 1 else { return }
                let proposed = CGSize(width: offset.width + value.translation.width,
                                      height: offset.height + value.translation.height)
                offset = clampedOffsetValue(for: scale, in: stage, proposed: proposed)
            }
    }

    // ─── Zoom bookkeeping ────────────────────────────────────────────────────

    private func clampedScale(_ s: CGFloat) -> CGFloat { min(max(s, 1), maxZoom) }

    private func resetZoom() {
        scale = 1; offset = .zero
        if zoomed { zoomed = false }
    }
    private func syncZoomedFlag() {
        let z = scale > 1.01
        if z != zoomed { zoomed = z }
    }

    /// Keep the magnified content from panning past its own edges.
    private func clampedOffset(for scale: CGFloat, in stage: CGSize, proposed: CGSize) -> CGSize {
        clampedOffsetValue(for: scale, in: stage, proposed: proposed)
    }
    private func clampedOffsetValue(for scale: CGFloat, in stage: CGSize, proposed: CGSize) -> CGSize {
        guard scale > 1 else { return .zero }
        let maxX = (stage.width * (scale - 1)) / 2
        let maxY = (stage.height * (scale - 1)) / 2
        return CGSize(width: min(max(proposed.width, -maxX), maxX),
                      height: min(max(proposed.height, -maxY), maxY))
    }

    private func primeLift(page n: Int) async {
        guard lift.analysis(for: n) == nil,
              let url = MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 1400),
              let img = await RemoteImageCache.shared.image(url) else { return }
        lift.analyze(page: n, image: img)
    }

    /// The rect the fitted page image actually occupies inside its cell.
    private func fittedRect(in size: CGSize) -> CGRect {
        let aspect: CGFloat = 0.707
        let target = size.width / size.height
        var w = size.width, h = size.height
        if aspect > target { h = w / aspect } else { w = h * aspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

// ─── SpreadRest — the ladder's resting rung: the bound spread, fit to width ──
//
// The default view (owner: "see spread first"). It does not magnify; it reads
// pinch INTENT: pinch-IN commits to the single page under the fingers (descend),
// pinch-OUT opens the whole-issue grid (ascend). A tap toggles chrome. The
// parent pager owns horizontal swipes here — one rung up from the page.

struct SpreadRest: View {
    let issue: MagazineService.Issue
    let pages: [Int]
    var onDescend: (_ page: Int) -> Void
    var onGrid: () -> Void
    var onTapChrome: () -> Void

    @GestureState private var touch: CGPoint = .zero

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { n in
                    CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 1400)) { img in
                        img.resizable().scaledToFit()
                    } placeholder: {
                        CachedAsyncImage(url: MagazineService.pageRenderURL(slug: issue.slug, page: n, width: 96)) { low in
                            low.resizable().scaledToFit().blur(radius: 14).opacity(0.9)
                        } placeholder: { Color.roomBackground }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { _ in onTapChrome() }
            )
            // A single-finger tracker gives the pinch a rough centroid → which page.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0).updating($touch) { v, s, _ in s = v.location }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onEnded { value in
                        if value > 1.2 { onDescend(pageUnder(x: touch.x, width: geo.size.width)) }
                        else if value < 0.8 { onGrid() }
                    }
            )
        }
        .clipped()
    }

    private func pageUnder(x: CGFloat, width: CGFloat) -> Int {
        guard pages.count > 1 else { return pages.first ?? 1 }
        return x < width / 2 ? pages[0] : pages[1]
    }
}
