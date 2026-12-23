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
    let pageAspect:CGFloat
    let selected:Bool
    @ObservedObject var lift: SubjectLiftEngine
    @Binding var lifted: SubjectLiftEngine.Subject?
    @Binding var liftedPage: Int?
    /// True whenever this spread is magnified — the reader hides chrome and the
    /// pager stops stealing horizontal drags.
    @Binding var zoomed: Bool
    var onLift: (_ page:Int, _ point:CGPoint?, _ held:Bool) -> Void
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
            let url = MagazineService.pageURL(slug:issue.slug,page:n)
            ZStack {
                CachedAsyncImage(url:url, retryLabel: "Reload page \(n)") { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.roomBackground.overlay(ProgressView().tint(Color.roomInkSoft))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if lifted != nil && liftedPage == n {
                    SubjectLiftOverlay(analysis: lift.analysis(for:url), lifted: lifted, pageRect: rect)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { v in
                    guard selected, rect.contains(v.location) else { return }
                    let p = CGPoint(x: (v.location.x - rect.minX) / rect.width,
                                    y: (v.location.y - rect.minY) / rect.height)
                    onLift(n,p,false)
                }
            )
            .gesture(PrintPress { location in
                guard selected, rect.contains(location) else { return }
                onLift(n,CGPoint(x:(location.x - rect.minX)/rect.width,
                                 y:(location.y - rect.minY)/rect.height),true)
            })
            .accessibilityIdentifier("print.image.\(n)")
            .accessibilityAction(named:"Inspect the clothes") { onLift(n,nil,true) }
            .task(id:selected ? url:nil) {
                // A paged strip can prepare adjacent views. Run image
                // analysis only for the page the reader settles on.
                guard selected else { return }
                do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
                await primeLift(url)
            }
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

    private func primeLift(_ url:URL) async {
        guard lift.analysis(for:url) == nil,
              let img = await RemoteImageCache.shared.image(url), !Task.isCancelled else { return }
        lift.analyze(page:url,image:img)
    }

    /// The rect the fitted page image actually occupies inside its cell.
    private func fittedRect(in size: CGSize) -> CGRect {
        let aspect = pageAspect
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
    var onTurn: (Int) -> Void
    var onDescend: (_ page: Int) -> Void
    var onGrid: () -> Void
    var onInspect: (Int,CGPoint?) -> Void

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { n in
                    CachedAsyncImage(url: MagazineService.pageURL(slug: issue.slug, page: n), retryLabel: "Reload page \(n)") { img in
                        img.resizable().scaledToFit()
                            .accessibilityLabel("Page \(n)")
                            .accessibilityIdentifier("print.spread.\(n)")
                            .accessibilityAction(named:"Inspect the clothes") { onInspect(n,nil) }
                            .overlay {
                                GeometryReader { image in
                                    Color.clear.contentShape(Rectangle()).gesture(PrintPress { point in
                                        guard image.size.width > 0, image.size.height > 0 else { return }
                                        onInspect(n,CGPoint(x:point.x/image.size.width,y:point.y/image.size.height))
                                    })
                                }
                            }
                    } placeholder: {
                        Color.roomBackground.overlay(ProgressView().tint(Color.roomInkSoft))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { tap in
                    if tap.location.x < 64 { onTurn(-1) }
                    else if tap.location.x > geo.size.width - 64 { onTurn(1) }
                    else { onDescend(pageUnder(x:tap.location.x,width:geo.size.width)) }
                }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onEnded { value in
                        if value.magnification > 1.2 {
                            onDescend(pageUnder(x: value.startAnchor.x * geo.size.width, width: geo.size.width))
                        } else if value.magnification < 0.8 { onGrid() }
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

/// Keep a stationary press's coordinates, even before Vision finishes.
/// The local coordinate space follows the zoom and pan of this page.
private struct PrintPress: UIGestureRecognizerRepresentable {
    let press: (CGPoint) -> Void
    func makeUIGestureRecognizer(context:Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.36
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer:UILongPressGestureRecognizer,context:Context) {
        if recognizer.state == .began { press(context.converter.localLocation) }
    }
}
