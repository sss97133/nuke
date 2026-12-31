// LibraryDetail.swift — the fullscreen pager: swipe between photos, pinch-zoom/pan
// into one (the Photos pattern), opened via the iOS 26 zoom transition from the grid.
//
// Operating table: source → LibraryStore.swift · glasses → LibraryGlasses.swift ·
// grid screen → LibraryView.swift. (The info page / ledger will hang off here.)

import Photos
import SwiftUI
import UIKit

struct LibraryDetailView: View {
    /// Optional scoped page set (global LibraryStore indices). nil = the whole
    /// library (the grid's behavior); a day drill passes that day's indices so the
    /// pager swipes only within the day. `startIndex` is always a global index.
    let indices: [Int]?
    let localOnly: Bool
    let bounds: Range<Int>?
    let showDay: ((Date, Int) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var focus: LibraryFocus
    @ObservedObject private var library = LibraryStore.shared
    private var index: Int { focus.index }
    @State private var showInfo = false
    @State private var link: LibraryPhotoLink?
    @EnvironmentObject private var session: SessionStore
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var serverPrivacy = LibraryServerPrivacy.shared
    @ObservedObject private var sharing = PhotoSharing.shared
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur

    private func cover(_ id: String) -> LibraryPixelVerdict? {
        LibraryPhotoLink.cover(id: id, revealed: focus.revealed, mode: personalMode,
                               verdict: overlay.pixelVerdict(id, server: serverPrivacy.reason(for: id)))
    }

    private var visibleID: String? {
        guard let id = LibraryStore.shared.asset(at: index)?.localIdentifier, cover(id) == nil else { return nil }
        return id
    }

    init(startIndex: Int, indices: [Int]? = nil, localOnly: Bool = false,
         bounds: Range<Int>? = nil, showDay: ((Date, Int) -> Void)? = nil) {
        self.bounds = bounds
        self.showDay = showDay
        self.indices = indices
        self.localOnly = localOnly
        _focus = StateObject(wrappedValue: LibraryFocus(startIndex))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            LibraryPageController(order: LibraryPageOrder(count: library.count, indices: indices, bounds: bounds),
                                  focus: focus, localOnly: localOnly)
                .id(ObjectIdentifier(library.assets))
                .ignoresSafeArea()

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: .circle) // glass-control: photo viewer button
                }
                .accessibilityLabel("Close")
                Spacer()
                if let id = visibleID, let asset = library.asset(at: index), asset.localIdentifier == id,
                   let date = asset.creationDate {
                    if let showDay, bounds == nil {
                        Button {
                            guard visibleID == id else { return }
                            showDay(date, index)
                            dismiss()
                        } label: {
                            VStack(spacing: 2) {
                                Text(date.formatted(date: .abbreviated, time: .standard)).font(.subheadline.weight(.medium))
                                Label("Show this day", systemImage: "square.grid.3x3").font(.caption)
                            }
                            .multilineTextAlignment(.center).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.black.opacity(0.55), in: Capsule())
                        }
                        .accessibilityLabel("Show this day")
                        .accessibilityValue(date.formatted(date: .abbreviated, time: .standard))
                        .accessibilityIdentifier("library.showDay")
                    } else {
                        Text(date.formatted(date: .abbreviated, time: .standard))
                            .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.white)
                            .accessibilityIdentifier("library.capturedAt")
                            .padding(8).background(.black.opacity(0.55), in: Capsule())
                    }
                    Spacer()
                }
                if visibleID != nil {
                    Button { showInfo = true } label: {
                        Image(systemName: "info.circle")
                            .font(.title3).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: .circle) // glass-control: photo viewer button
                    }
                    .accessibilityLabel("Photo info")
                }
            }
            .padding()
        }
        // Every group this photo belongs to (its vehicle, you, its organizations, make, model,
        // cohort, place, session), each opening that group. Needs the network and a session, so the
        // album drill's local-only mode leaves it out.
        .overlay(alignment: .bottom) {
            if !localOnly, sharing.state != .byHand, let viewer = session.viewerId, viewer == SupabaseService.currentUserId,
               let id = visibleID, let asset = LibraryStore.shared.asset(at: index), asset.localIdentifier == id {
                PhotoCohortStrip(localIdentifier: id, deviceLocation: asset.location?.coordinate) { result in
                    link = result?.vehicle.map { LibraryPhotoLink(asset: id, account: viewer, vehicle: $0.id) }
                }
                .id(id)
            }
        }
        .onChange(of: library.assets) { previous, current in
            // A changed fetch can move every global index. Never continue a
            // reveal, info sheet or album scope against a different asset.
            guard indices == nil, bounds == nil, index >= 0, index < previous.count, index < current.count,
                  previous.object(at: index).localIdentifier == current.object(at: index).localIdentifier else {
                focus.revealed = nil
                showInfo = false
                link = nil
                dismiss()
                return
            }
        }
        .onChange(of: index) { _, _ in focus.revealed = nil; showInfo = false; link = nil }
        .onChange(of: visibleID) { _, id in if id == nil { showInfo = false; link = nil } }
        .onChange(of: session.viewerId) { _, _ in focus.revealed = nil; showInfo = false; link = nil }
        .sheet(isPresented: $showInfo) {
            if let id = visibleID, let asset = LibraryStore.shared.asset(at: index), id == asset.localIdentifier {
                LibraryInfoView(asset: asset, localOnly: localOnly,
                                currentLink: link?.destination(id: id, viewer: session.viewerId,
                                                               account: SupabaseService.currentUserId))
            }
        }
    }
}

/// A covered photo also covers its place, organization and vehicle. The
/// information sheet uses the same resolved vehicle as the strip, never a
/// vehicle id left in the on-device analysis cache.
struct LibraryPhotoLink {
    let asset: String
    let account: String
    let vehicle: String

    func destination(id: String, viewer: String?, account current: String?) -> String? {
        asset == id && account == viewer && account == current ? vehicle : nil
    }

    static func cover(id: String, revealed: String?, mode: PersonalMode,
                      verdict: @autoclosure () -> LibraryPixelVerdict) -> LibraryPixelVerdict? {
        guard mode != .show, revealed != id else { return nil }
        let status = verdict()
        return status.paintsPixels ? nil : status
    }
}

// The standard page controller asks for a neighbor on demand. A full
// library never becomes an Array of page indices or a SwiftUI page list.
struct LibraryPageOrder {
    let count: Int
    let indices: [Int]?
    var bounds: Range<Int>? = nil

    func neighbor(of index: Int, step: Int) -> Int? {
        if let indices {
            guard let position = indices.firstIndex(of: index),
                  indices.indices.contains(position + step) else { return nil }
            let candidate = indices[position + step]
            return (0..<count).contains(candidate) ? candidate : nil
        }
        let candidate = index + step
        if let bounds, !bounds.contains(candidate) { return nil }
        return (0..<count).contains(candidate) ? candidate : nil
    }
}

@MainActor
private final class LibraryFocus: ObservableObject {
    @Published var index: Int
    @Published var revealed: String?
    init(_ index: Int) { self.index = index }
}

private struct LibraryPageController: UIViewControllerRepresentable {
    let order: LibraryPageOrder
    let focus: LibraryFocus
    let localOnly: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pages = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pages.dataSource = context.coordinator
        pages.delegate = context.coordinator
        if let first = context.coordinator.page(focus.index) {
            pages.setViewControllers([first], direction: .forward, animated: false)
        }
        return pages
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        typealias Host = UIHostingController<LibraryDetailPage>
        private let source: LibraryPageController

        init(_ source: LibraryPageController) { self.source = source }

        func page(_ index: Int) -> Host? {
            guard let asset = LibraryStore.shared.asset(at: index) else { return nil }
            let host = Host(rootView: LibraryDetailPage(index: index, asset: asset,
                                                        localOnly: source.localOnly, focus: source.focus))
            host.view.backgroundColor = .black
            return host
        }

        func neighbor(_ view: UIViewController, _ step: Int) -> Host? {
            guard let current = view as? Host,
                  let next = source.order.neighbor(of: current.rootView.index, step: step) else { return nil }
            return page(next)
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerBefore view: UIViewController) -> UIViewController? {
            neighbor(view, -1)
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerAfter view: UIViewController) -> UIViewController? {
            neighbor(view, 1)
        }

        func pageViewController(_ pages: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let selected = pages.viewControllers?.first as? Host else { return }
            source.focus.revealed = nil
            source.focus.index = selected.rootView.index
        }
    }
}

private struct LibraryDetailPage: View {
    let index: Int
    let asset: PHAsset
    let localOnly: Bool
    @ObservedObject var focus: LibraryFocus
    @State private var displayed = false
    @StateObject private var pixels = LibraryDetailImage()
    private var localID: String { asset.localIdentifier }
    private var selected: Bool { index == focus.index }
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var serverPrivacy = LibraryServerPrivacy.shared
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur

    /// The same fail-closed gate as the grid: the fullscreen page never paints what the cell covers.
    private var cover: LibraryPixelVerdict? {
        return LibraryPhotoLink.cover(id: localID, revealed: focus.revealed, mode: personalMode,
                                      verdict: overlay.pixelVerdict(localID, server: serverPrivacy.reason(for: localID)))
    }

    var body: some View {
        ZStack {
            if let cover {
                let unread = cover == .unchecked && overlay.unread.contains(localID)
                VStack(spacing: 14) {
                    Image(systemName: unread ? "exclamationmark.shield" : (cover == .unchecked ? "hourglass" : "eye.slash"))
                        .font(.largeTitle)
                    Text(unread ? "Privacy check unavailable" : cover.coverText).font(.headline)
                    if unread {
                        Text(localOnly ? "Try again when the original is on this device." :
                                "Try again with Photos. This can download an iCloud preview for the on-device check.")
                            .font(.footnote).multilineTextAlignment(.center)
                        Button("Retry privacy check") {
                            guard selected, displayed else { return }
                            overlay.recheck(localID, allowNetwork: !localOnly)
                        }
                        .buttonStyle(.bordered).tint(.white)
                    } else {
                        Text(cover == .unchecked
                             ? "Nuke is checking this photo on your device."
                             : "Covered so it doesn't show on screen.")
                            .font(.footnote).multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Button("Show this photo") { focus.revealed = localID }
                        .buttonStyle(.bordered).tint(.white)
                }
                .foregroundStyle(.white)
                .padding(32)
            } else {
                if let image = pixels.image {
                    FittedZoomableImage(image: image)
                        .accessibilityLabel("Library photo")
                }
                if pixels.unavailable {
                    VStack(spacing: 10) {
                        if pixels.image != nil { Spacer() }
                        Text(pixels.image != nil ? "Showing a preview" :
                                (localOnly ? "Original unavailable on this device" : "Photo unavailable"))
                        Button("Try again") { load() }.buttonStyle(.bordered)
                    }
                    .foregroundStyle(.white)
                    .padding(.bottom, pixels.image != nil ? 90 : 0)
                } else if pixels.image == nil {
                    ProgressView().tint(.white).accessibilityLabel(pixels.refining ? "Loading from Photos" : "Opening photo")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            displayed = true
            if selected { overlay.recheck(localID, allowNetwork: false) }
            load()
        }
        .onChange(of: selected) { _, active in
            if active && displayed { overlay.recheck(localID, allowNetwork: false) }
            load()
        }
        .onChange(of: cover == nil) { _, _ in load() }
        .onDisappear { displayed = false; pixels.stop() }
    }

    private func load() {
        guard displayed, cover == nil else { pixels.stop(); return }
        pixels.open(asset, localOnly: localOnly, selected: selected)
    }
}

/// Pinch-zoom / pan / double-tap image — UIScrollView-backed, the Photos pattern.
/// Scrolling is DISABLED at min zoom so the page-swipe (the pager) takes over; once
/// you zoom in, panning moves within the photo. Double-tap toggles 1× ↔ 2.5×.
struct FittedZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = FittingScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear
        scroll.isScrollEnabled = false                 // min zoom → the pager pages

        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = true
        scroll.addSubview(iv)
        context.coordinator.imageView = iv
        context.coordinator.scrollView = scroll

        let dt = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dt.numberOfTapsRequired = 2
        iv.addGestureRecognizer(dt)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let c = context.coordinator
        if c.imageView?.image !== image { c.imageView?.image = image }
        if scroll.zoomScale <= scroll.minimumZoomScale, let iv = c.imageView,
           scroll.bounds.size != .zero, iv.frame.size != scroll.bounds.size {
            iv.frame = CGRect(origin: .zero, size: scroll.bounds.size)
            scroll.contentSize = scroll.bounds.size
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Fits the image view to the visible bounds on every layout pass while at minimum zoom.
    /// `UIImageView(image:)` starts at the photo's pixel size (a 4032-pixel photo is a 4032-point
    /// view); updateUIView ran before the scroll view had bounds, so the photo opened zoomed into
    /// one corner instead of fitting the screen (owner, 2026-10-15).
    final class FittingScrollView: UIScrollView {
        override func layoutSubviews() {
            super.layoutSubviews()
            guard zoomScale <= minimumZoomScale, bounds.size != .zero,
                  let iv = subviews.first(where: { $0 is UIImageView }) else { return }
            if iv.frame.size != bounds.size {
                iv.frame = CGRect(origin: .zero, size: bounds.size)
                contentSize = bounds.size
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let b = scrollView.bounds.size, c = scrollView.contentSize
            let x = max(0, (b.width - c.width) / 2), y = max(0, (b.height - c.height) / 2)
            scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            scrollView.isScrollEnabled = scrollView.zoomScale > scrollView.minimumZoomScale
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let scroll = scrollView else { return }
            if scroll.zoomScale > scroll.minimumZoomScale {
                scroll.setZoomScale(scroll.minimumZoomScale, animated: true)
            } else {
                let p = g.location(in: imageView)
                let z: CGFloat = 2.5
                let size = CGSize(width: scroll.bounds.width / z, height: scroll.bounds.height / z)
                scroll.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}
