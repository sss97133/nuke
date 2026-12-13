// LibraryDetail.swift — the fullscreen pager: swipe between photos, pinch-zoom/pan
// into one (the Photos pattern), opened via the iOS 26 zoom transition from the grid.
//
// Operating table: source → LibraryStore.swift · glasses → LibraryGlasses.swift ·
// grid screen → LibraryView.swift. (The info page / ledger will hang off here.)

import Photos
import SwiftUI
import UIKit

struct LibraryDetailView: View {
    let startIndex: Int
    /// Optional scoped page set (global LibraryStore indices). nil = the whole
    /// library (the grid's behavior); a day drill passes that day's indices so the
    /// pager swipes only within the day. `startIndex` is always a global index.
    let indices: [Int]?
    let localOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var showInfo = false
    @State private var revealed: String?
    @State private var link: LibraryPhotoLink?
    @EnvironmentObject private var session: SessionStore
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var serverPrivacy = LibraryServerPrivacy.shared
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur

    private func cover(_ id: String) -> LibraryPixelVerdict? {
        LibraryPhotoLink.cover(id: id, revealed: revealed, mode: personalMode,
                               verdict: overlay.pixelVerdict(id, server: serverPrivacy.reason(for: id)))
    }

    private var visibleID: String? {
        guard let id = LibraryStore.shared.asset(at: index)?.localIdentifier, cover(id) == nil else { return nil }
        return id
    }

    init(startIndex: Int, indices: [Int]? = nil, localOnly: Bool = false) {
        self.startIndex = startIndex
        self.indices = indices
        self.localOnly = localOnly
        _index = State(initialValue: startIndex)
    }

    private var pages: [Int] { indices ?? Array(0..<LibraryStore.shared.count) }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(pages, id: \.self) { idx in
                    LibraryDetailPage(index: idx, localOnly: localOnly, revealed: $revealed).tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline).foregroundStyle(.white)
                        .padding(10).background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
                if visibleID != nil {
                    Button { showInfo = true } label: {
                        Image(systemName: "info.circle")
                            .font(.title3).foregroundStyle(.white)
                            .padding(10).background(.black.opacity(0.4), in: Circle())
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
            if !localOnly, let viewer = session.viewerId, viewer == SupabaseService.currentUserId,
               let id = visibleID, let asset = LibraryStore.shared.asset(at: index), asset.localIdentifier == id {
                PhotoCohortStrip(localIdentifier: id, deviceLocation: asset.location?.coordinate) { result in
                    link = result?.vehicle.map { LibraryPhotoLink(asset: id, account: viewer, vehicle: $0.id) }
                }
                .id(id)
            }
        }
        .onChange(of: index) { _, _ in revealed = nil; showInfo = false; link = nil }
        .onChange(of: visibleID) { _, id in if id == nil { showInfo = false; link = nil } }
        .onChange(of: session.viewerId) { _, _ in revealed = nil; showInfo = false; link = nil }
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

private struct LibraryDetailPage: View {
    let index: Int
    let localOnly: Bool
    @State private var image: UIImage?
    @State private var loaded = false
    @State private var localID: String?
    /// The owner tapped "Show this photo" on this page. Not stored: the next open is covered again.
    @Binding var revealed: String?
    @ObservedObject private var overlay = LibraryOverlayStore.shared
    @ObservedObject private var serverPrivacy = LibraryServerPrivacy.shared
    @AppStorage("personalMode.v2") private var personalMode = PersonalMode.blur

    /// The same fail-closed gate as the grid: the fullscreen page never paints what the cell covers.
    private var cover: LibraryPixelVerdict? {
        guard let localID else { return .unchecked }
        return LibraryPhotoLink.cover(id: localID, revealed: revealed, mode: personalMode,
                                      verdict: overlay.pixelVerdict(localID, server: serverPrivacy.reason(for: localID)))
    }

    var body: some View {
        ZStack {
            if let cover {
                VStack(spacing: 14) {
                    Image(systemName: cover == .unchecked ? "hourglass" : "eye.slash")
                        .font(.largeTitle)
                    Text(cover.coverText).font(.headline)
                    Text(cover == .unchecked
                         ? "Nuke hasn't finished checking this photo for private content."
                         : "Covered so it doesn't show on screen.")
                        .font(.footnote).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.7))
                    Button("Show this photo") { revealed = localID }
                        .buttonStyle(.bordered).tint(.white)
                }
                .foregroundStyle(.white)
                .padding(32)
            } else if let image {
                FittedZoomableImage(image: image)
            } else if loaded {
                Text("Original unavailable on this device")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: index) {
            image = nil; loaded = false; localID = nil
            guard let asset = LibraryStore.shared.asset(at: index) else { loaded = true; return }
            localID = asset.localIdentifier
            overlay.recheck(asset.localIdentifier, allowNetwork: !localOnly)
            image = await LibraryStore.shared.fullImage(for: asset, allowNetwork: !localOnly, original: localOnly)
            loaded = true
        }
    }
}

/// Pinch-zoom / pan / double-tap image — UIScrollView-backed, the Photos pattern.
/// Scrolling is DISABLED at min zoom so the page-swipe (TabView) takes over; once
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
        scroll.isScrollEnabled = false                 // min zoom → TabView pages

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
