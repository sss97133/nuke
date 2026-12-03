// NukeWorkLiveActivity.swift — how the photo-work Live Activity looks on the Lock Screen and in the
// Dynamic Island (compact, minimal, expanded). Pure drawing: the app decides every value
// (NukeWorkAttributes.ContentState). A tap anywhere opens the app on the per-photo list.
//
// One element: a drawn liquid-glass marble. While work runs, the photo the server read last sits
// inside it, magnified like it is behind a lens, and the highlight drifts one step per update
// (`beat`). No percent and no counts in the island (owner, 2026-12-03: the 0% and jumping totals
// said nothing). The marble is drawn, not `.glassEffect()`: the island is black, so system glass has
// nothing to refract and renders as a dull haze.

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

/// A drawn liquid-glass marble: clear body, refracted photo, bright fresnel rim, caustic glow at the
/// bottom and a specular highlight that drifts with `beat`.
struct GlassMarble: View {
    let state: NukeWorkAttributes.ContentState
    var size: CGFloat

    private var beat: Int { state.beat ?? 0 }
    /// Golden-angle steps: each beat lands the highlight somewhere new on a small orbit.
    private var angle: Double { Double(beat) * 2.399963 }
    private var drift: CGSize {
        state.phase == .done ? .zero
            : CGSize(width: cos(angle) * size * 0.06, height: sin(angle) * size * 0.05)
    }
    private var photo: UIImage? { state.thumb.flatMap(UIImage.init(data:)) }

    var body: some View {
        ZStack {
            // Body: mostly clear, a cool depth toward the rim so it reads as a solid sphere on black.
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.10),
                                              Color(red: 0.55, green: 0.75, blue: 1.0).opacity(0.22),
                                              Color(red: 0.35, green: 0.55, blue: 0.95).opacity(0.38)],
                                     center: UnitPoint(x: 0.42, y: 0.38), startRadius: 0, endRadius: size * 0.55))

            // The photo, behind the lens: magnified, pushed opposite the highlight, edges falling off.
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .scaleEffect(1.35)
                    .offset(x: -drift.width * 1.6, y: -drift.height * 1.6)
                    .clipShape(Circle())
                    .mask(RadialGradient(colors: [.white, .white, .white.opacity(0.35)],
                                         center: .center, startRadius: 0, endRadius: size * 0.52))
                    .saturation(1.15)
            }

            // Caustic: light gathered at the bottom, the way a real marble focuses it.
            Ellipse()
                .fill(RadialGradient(colors: [Color.white.opacity(0.55), .clear],
                                     center: .center, startRadius: 0, endRadius: size * 0.32))
                .frame(width: size * 0.62, height: size * 0.26)
                .offset(x: -drift.width * 0.8, y: size * 0.30)
                .blendMode(.plusLighter)

            // Fresnel rim: bright where the edge turns from the light, thin everywhere.
            Circle()
                .strokeBorder(AngularGradient(colors: [.white.opacity(0.95), .white.opacity(0.15), .white.opacity(0.55),
                                                       .white.opacity(0.10), .white.opacity(0.95)],
                                              center: .center, angle: .radians(angle * 0.5)),
                              lineWidth: max(1, size * 0.05))
                .blur(radius: size * 0.012)

            // Inner shadow ring: gives the rim thickness, so it reads as glass, not a halo.
            Circle()
                .strokeBorder(Color.black.opacity(0.35), lineWidth: max(0.5, size * 0.035))
                .padding(size * 0.05)
                .blur(radius: size * 0.03)

            // Specular highlight, top-left, drifting.
            Ellipse()
                .fill(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.36, height: size * 0.17)
                .rotationEffect(.degrees(-28))
                .offset(x: -size * 0.16 + drift.width, y: -size * 0.24 + drift.height)
                .blendMode(.plusLighter)
            Circle()
                .fill(Color.white)
                .frame(width: size * 0.07, height: size * 0.07)
                .offset(x: -size * 0.24 + drift.width, y: -size * 0.12 + drift.height)
                .blur(radius: size * 0.01)

            if state.phase == .done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: size * 0.04)
            }
        }
        .frame(width: size, height: size)
        .compositingGroup()
        .animation(.easeInOut(duration: 2), value: beat)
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
