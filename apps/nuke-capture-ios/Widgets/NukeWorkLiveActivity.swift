// NukeWorkLiveActivity.swift — how the photo-work Live Activity looks on the Lock Screen and in the
// Dynamic Island (compact, minimal, expanded). Pure drawing: the app decides every value
// (NukeWorkAttributes.ContentState). A tap anywhere opens the app on the per-photo list.
//
// One element: a liquid-glass marble. While work runs, the photo the server read last sits behind
// it, bent at the rim the way glass bends it; its light walks round the edge one step per update
// (`beat`). No percent and no counts in the island (owner, 2026-12-03: the 0% and jumping totals
// said nothing). Not `.glassEffect()`: the island is black, so system glass has nothing to refract.

import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

struct NukeWorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NukeWorkAttributes.self) { context in
            NukeWorkLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.55))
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

/// The liquid-glass marble. The app renders the optics (GlassOrbRenderer: refraction, color split, rim
/// light) and sends the bitmap; this view only places it, cross-fading from beat to beat. Without a
/// bitmap (older app build) it draws a clear ring rather than inventing glass.
struct GlassMarble: View {
    let state: NukeWorkAttributes.ContentState
    var size: CGFloat

    private var orb: UIImage? { state.orb.flatMap(UIImage.init(data:)) }

    var body: some View {
        ZStack {
            if let orb {
                Image(uiImage: orb)
                    .resizable()
                    .interpolation(.high)
                    .id(state.beat ?? 0)
                    .transition(.opacity)
            } else {
                Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: max(1, size * 0.04))
            }
            if state.phase == .done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: size * 0.05)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .animation(.easeInOut(duration: 2), value: state.beat ?? 0)
        .accessibilityLabel(state.phase == .done ? "Nuke finished" : "Nuke is working")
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
