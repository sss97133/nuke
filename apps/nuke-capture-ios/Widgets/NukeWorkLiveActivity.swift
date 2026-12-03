// NukeWorkLiveActivity.swift — how the photo-work Live Activity looks on the Lock Screen and in the
// Dynamic Island (compact, minimal, expanded). Pure drawing: the app decides every value
// (NukeWorkAttributes.ContentState). A tap anywhere opens the app on the per-photo list.
//
// One element in the compact island: a round marble holding the photo the server read last, drifting one
// step per update (`beat`). No percent and no counts (owner, 2026-12-03: the 0% and jumping totals said
// nothing). The card adds the vehicle: only identity art Postgres binds to it, else its year and model as type.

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
                DynamicIslandExpandedRegion(.bottom) {
                    NukeWorkCard(state: state, isStale: context.isStale, photoSide: 60)
                }
            } compactLeading: {
                // Zones (owner, 2026-12-03): the compact island holds one marble and nothing that widens it.
                GlassMarble(state: state, size: 22)
            } compactTrailing: {
                EmptyView()
            } minimal: {
                GlassMarble(state: state, size: 22)
            }
            .widgetURL(NukeWorkFormat.deepLink)
            .keylineTint(Color.white.opacity(0.35))
        }
    }
}

/// One identity cut Postgres bound to the vehicle (`vehicle_identity_artwork`), drawn white from its
/// coverage mask at a fixed height.
struct IdentityMark: View {
    let mark: NukeWorkAttributes.ContentState.Mark
    var height: CGFloat

    var body: some View {
        if let image = UIImage(data: mark.mask) {
            Rectangle().fill(.white)
                .mask { Image(uiImage: image).resizable().interpolation(.high).luminanceToAlpha() }
                .aspectRatio(CGFloat(mark.aspect), contentMode: .fit)
                .frame(maxHeight: height)
                .layoutPriority(-1)
        }
    }
}

/// The card: the photo being read, large enough to recognise, beside the vehicle drawn from its own
/// marks (wordmark, year, model) and what the photo shows.
struct NukeWorkCard: View {
    let state: NukeWorkAttributes.ContentState
    let isStale: Bool
    var photoSide: CGFloat = 64

    private var hasVehicle: Bool { state.year != nil || state.model != nil || !(state.marks ?? []).isEmpty }
    private func mark(_ role: String) -> NukeWorkAttributes.ContentState.Mark? { state.marks?.first { $0.role == role } }
    private var scene: String? {
        if isStale && state.phase != .done { return "Paused · open Nuke" }
        if state.phase == .done { return "Finished" }
        return state.caption ?? (state.phase == .uploading ? "Sending photos" : "Reading photos")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            GlassMarble(state: state, size: photoSide)
            VStack(alignment: .leading, spacing: 3) {
                if hasVehicle {
                    // Bound cuts replace their words; a role with no bound cut stays type.
                    HStack(alignment: .center, spacing: 7) {
                        if let y = mark("year") { IdentityMark(mark: y, height: 18) }
                        else if let year = state.year {
                            Text(String(year))
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        if let make = mark("make") { IdentityMark(mark: make, height: 14) }
                        if let model = mark("model") { IdentityMark(mark: model, height: 18) }
                        else if let model = state.model {
                            Text(model)
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: 190, alignment: .leading)
                }
                if let scene {
                    Text(hasVehicle ? scene.uppercased() : scene)
                        .font(hasVehicle ? .caption2.weight(.semibold) : .headline)
                        .tracking(hasVehicle ? 1.4 : 0)
                        .foregroundStyle(.white.opacity(hasVehicle ? 0.6 : 1))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 0)
        }
        .animation(.easeInOut(duration: 0.6), value: scene)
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
    /// Small marks are round; the card's photo is a rounded square so the picture reads.
    private var shape: AnyShape { size >= 40 ? AnyShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)) : AnyShape(Circle()) }
    private var drift: CGSize {
        let a = Double(beat) * 2.399963
        return state.phase == .done ? .zero : CGSize(width: cos(a) * size * 0.05, height: sin(a) * size * 0.05)
    }

    var body: some View {
        ZStack {
            behind
                .frame(width: size * 1.12, height: size * 1.12)
                .offset(drift)
                .frame(width: size, height: size)
                .clipShape(shape)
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
        NukeWorkCard(state: state, isStale: isStale, photoSide: 64)
            .padding(14)
    }
}
