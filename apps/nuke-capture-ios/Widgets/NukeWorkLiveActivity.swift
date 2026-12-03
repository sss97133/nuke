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
                DynamicIslandExpandedRegion(.bottom) {
                    NukeWorkCard(state: state, isStale: context.isStale, photoSide: 60)
                }
            } compactLeading: {
                if state.makeAsset != nil {
                    VehicleWordmark(state: state, height: 11, maxWidth: 64)
                        .padding(.leading, 2)
                } else {
                    GlassMarble(state: state, size: 22)
                }
            } compactTrailing: {
                if state.makeAsset != nil { GlassMarble(state: state, size: 22) }
            } minimal: {
                GlassMarble(state: state, size: 22)
            }
            .widgetURL(NukeWorkFormat.deepLink)
            .keylineTint(Color.white.opacity(0.35))
        }
    }
}

/// The make's own wordmark from the bundled catalogue (white when it is a template mark); its name
/// in type when the catalogue has no mark for it.
struct VehicleWordmark: View {
    let state: NukeWorkAttributes.ContentState
    var height: CGFloat
    var maxWidth: CGFloat

    var body: some View {
        if let asset = state.makeAsset, UIImage(named: asset) != nil {
            Image(asset)
                .renderingMode(state.makeTemplate == true ? .template : .original)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .frame(maxWidth: min(maxWidth, height * CGFloat(state.makeAspect ?? 4)), alignment: .leading)
                .frame(height: height, alignment: .leading)
                .accessibilityLabel(state.makeName ?? "")
        } else if let name = state.makeName {
            Text(name.uppercased())
                .font(.system(size: height * 0.9, weight: .heavy, design: .default))
                .tracking(height * 0.12)
                .foregroundStyle(.white)
                .lineLimit(1)
        }
    }
}

/// The card: the photo being read, large enough to recognise, beside the vehicle drawn from its own
/// marks (wordmark, year, model) and what the photo shows.
struct NukeWorkCard: View {
    let state: NukeWorkAttributes.ContentState
    let isStale: Bool
    var photoSide: CGFloat = 64

    private var hasVehicle: Bool { state.makeName != nil || state.year != nil || state.model != nil }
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
                    VehicleWordmark(state: state, height: 15, maxWidth: 150)
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let year = state.year {
                            Text(String(year))
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        if let model = state.model {
                            Text(model)
                                .font(.system(size: 18, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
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
