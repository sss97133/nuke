// FaceStrip.swift — the person's real crops, and NOTHING when there are none.
//
// The rule (owner): empty must collapse entirely — a placeholder that never
// fills reads as a dead black box. So this strip actually LOADS each crop off
// the cache (nil = failed), renders only the ones that arrived, and collapses
// to (almost) nothing if none do. No skeletons, no black boxes — a face or nothing.
//
// TWO bugs kept this dark before:
//  1. The crop URL from the web API embeds a stray newline
//     (`...supabase.co\n/storage/...`); `MagazineService.sanitizeURLString`
//     now strips it so `URL(string:)` succeeds and the crop actually fetches.
//  2. `.task` will NOT fire on a view that renders as an empty `Group`/EmptyView
//     — SwiftUI never hosts it, so the load never ran and the strip stayed dark
//     even for people WITH crops. The fix: a stable 1 pt-wide invisible anchor
//     that is always in the hierarchy, so the load task reliably runs; the strip
//     still collapses to an imperceptible sliver when there are no crops.
//
// Crops are cold-fetched (the person panel doesn't prefetch them and they queue
// behind the reader's page prefetch), so each one is appended AS it decodes
// rather than waiting for the whole set — faces land progressively.

import SwiftUI
import UIKit

struct FaceStrip: View {
    let faces: [MagazineService.EntitySummary.Face]
    var onTap: (Int) -> Void

    @State private var loaded: [(face: MagazineService.EntitySummary.Face, image: UIImage)] = []

    var body: some View {
        ZStack(alignment: .leading) {
            // Always-present, invisible host so the load .task reliably fires
            // (an empty Group would never be hosted). Collapses to a 1 pt sliver.
            Color.clear.frame(width: 1, height: 1)

            if !loaded.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(loaded, id: \.face.id) { item in
                            Button { Haptics.select(); onTap(item.face.page) } label: {
                                Image(uiImage: item.image)
                                    .resizable().scaledToFill()
                                    .frame(width: 76, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.roomHairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .transition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: faces.map(\.id)) { await load() }
    }

    private func load() async {
        loaded = []
        for f in faces.prefix(12) {
            guard let url = NukeImage.thumb(f.url, width: 200) ?? URL(string: f.url),
                  let img = await RemoteImageCache.shared.image(url) else { continue }
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.2)) {
                loaded.append((f, img))
            }
        }
    }
}
