// NukeWorkLiveActivity.swift — how the photo-work Live Activity looks on the Lock Screen and in the
// Dynamic Island (compact, minimal, expanded). Pure drawing: the app decides every value
// (NukeWorkAttributes.ContentState). A tap anywhere opens the app on the per-photo list.
//
// One element: a round marble holding the photo the server read last, drifting one step per update
// (`beat`). The Lock Screen card is left untinted so the system renders it as Liquid Glass. No percent and no counts
// in the island (owner, 2026-12-03: the 0% and jumping totals said nothing).

import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

struct NukeWorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NukeWorkAttributes.self) { context in
            NukeWorkLockScreenView(state: context.state, isStale: context.isStale)
                // No tint: the system draws the Lock Screen card as Liquid Glass itself.
                .activityBackgroundTint(nil)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(NukeWorkFormat.deepLink)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    GlassMarble(state: state, size: 52)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    NukeWorkCaption(state: state, isStale: context.isStale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                GlassMarble(state: state, size: 22)
            } compactTrailing: {
                // The island needs a trailing view; the marble is the whole message.
                EmptyView()
            } minimal: {
                GlassMarble(state: state, size: 22)
            }
            .widgetURL(NukeWorkFormat.deepLink)
            .keylineTint(Color.white.opacity(0.35))
        }
    }
}

/// What the marble is showing, in words: the photo's read ("Engine bay") and where it went.
struct NukeWorkCaption: View {
    let state: NukeWorkAttributes.ContentState
    let isStale: Bool

    private var title: String {
        if state.phase == .done { return "Finished" }
        if let caption = state.caption, !caption.isEmpty { return caption }
        return state.phase == .uploading ? "Sending photos" : "Reading photos"
    }

    private var line: String? {
        if isStale && state.phase != .done { return "Paused · open Nuke to continue" }
        if let detail = state.detail, !detail.isEmpty { return detail }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.opacity)
            if let line {
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: title)
        .accessibilityElement(children: .combine)
    }
}

/// The marble: the photo the server read last, or before one lands, soft color (MeshGradient), drifting
/// one step per update (`beat`). Not glass: `glassEffect` draws nothing inside a Live Activity (checked
/// on the iOS 26.5 simulator 2026-12-03: compact, expanded and Lock Screen). The Lock Screen card is the
/// system's own glass (untinted).
struct GlassMarble: View {
    let state: NukeWorkAttributes.ContentState
    var size: CGFloat

    private var beat: Int { state.beat ?? 0 }
    private var photo: UIImage? { state.photo.flatMap(UIImage.init(data:)) }
    private var drift: CGSize {
        let a = Double(beat) * 2.399963
        return state.phase == .done ? .zero : CGSize(width: cos(a) * size * 0.08, height: sin(a) * size * 0.08)
    }

    var body: some View {
        ZStack {
            behind
                .frame(width: size * 1.2, height: size * 1.2)
                .offset(drift)
                .frame(width: size, height: size)
                .clipShape(Circle())
            if state.phase == .done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeInOut(duration: 2), value: beat)
        .accessibilityLabel(state.phase == .done ? "Nuke finished" : "Nuke is working")
    }

    @ViewBuilder private var behind: some View {
        if let photo {
            Image(uiImage: photo).resizable().aspectRatio(contentMode: .fill)
        } else {
            let t = Float(beat % 8) / 8
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.3 + 0.4 * t, 0.7 - 0.4 * t], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                .purple, .pink, .orange,
                .blue, .pink, .orange,
                .indigo, .blue, .purple,
            ])
        }
    }
}

struct NukeWorkLockScreenView: View {
    let state: NukeWorkAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            GlassMarble(state: state, size: 48)
            NukeWorkCaption(state: state, isStale: isStale)
            Spacer(minLength: 0)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}
