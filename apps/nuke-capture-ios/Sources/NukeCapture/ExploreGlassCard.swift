// ExploreGlassCard.swift — the Liquid Glass control layer for the Explore card (concept, flag off by default).
//
// Three layers, and only one of them is glass (docs/design/LIQUID_GLASS_CARD.md):
//   photo  → the vehicle's photos, edge to edge in the pager. No scrim, no gradient, no shadow.
//   glass  → the controls that float over the photos and stay put while they page underneath (the #3740
//            fixed-overlay rule): the price button, the countdown door, the photo counter and the photo's
//            source. One GlassEffectContainer so neighbouring pieces blend and morph instead of stacking.
//            Under the photo: the page-kind lens and the action toolbar.
//   text   → the name, the line under it and the source's mark, plain on the page, unchanged.
//
// System materials only: Glass.regular(.interactive()), .buttonStyle(.glass), glassEffectID morphs. No custom
// shaders, no painted refraction. Glass never sits on glass: the page-kind tray is a plain system fill and only
// its lens is glass; the toolbar is one glass capsule holding plain buttons.
//
// Turn it on: Browse → Tune → Card style, or launch with `-explore.glassCard YES`.

import SwiftUI

/// The preview switch. Off unless the person (or a launch argument) turns it on.
enum ExploreGlassCardFlag {
    static let key = "explore.glassCard"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Codex motion: one curve, 180 ms, no bounce. Glass morphs ride it too.
enum ExploreGlassMotion {
    static let curve = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.18)
}

// MARK: Over the photo

/// What floats over a photo page. Same facts as ExploreCardOverlay (price, its label, the real end), nothing new.
@available(iOS 26, *)
struct ExploreGlassOverlay: View {
    let item: ExploreFeedItem
    var hasBidReading = false
    var onDrill: ((ExploreCardDrill) -> Void)? = nil
    var rail: ExplorePriceRail? = nil
    var onWhy: (() -> Void)? = nil
    /// "n / N" once the reel is read; nil hides it.
    var counter: String? = nil
    /// Where the photo on screen came from (photos after the cover); nil hides it.
    var photoSource: String? = nil
    /// The photo pages are showing. Off morphs the glass away instead of cutting it.
    var visible = true

    @Namespace private var glass

    var body: some View {
        TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
            let now = ServerClock.now(ctx.date)
            GlassEffectContainer(spacing: NukeSpace.md) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: NukeSpace.sm) {
                        if visible, let photoSource { readingCapsule(photoSource, id: "source", mono: false)
                                .accessibilityIdentifier("explore-photo-source") }
                        Spacer(minLength: 0)
                        if visible, let counter { readingCapsule(counter, id: "counter", mono: true)
                                .allowsHitTesting(false) }
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: NukeSpace.sm) {
                        if visible, let amt = item.amount { price(amt, now: now) }
                        Spacer(minLength: 0)
                        if visible, let ends = item.endsAt { clock(ends: ends, now: now) }
                    }
                }
                .padding(NukeSpace.md)
            }
            .animation(ExploreGlassMotion.curve, value: visible)
        }
    }

    // A reading (counter, photo source): clear glass so the text stays legible on any photo without a scrim.
    private func readingCapsule(_ text: String, id: String, mono: Bool) -> some View {
        Text(text)
            .font(mono ? .caption.monospacedDigit() : .caption)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 220, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .glassEffect(.clear, in: .capsule)
            .glassEffectID(id, in: glass)
            .glassEffectTransition(.matchedGeometry)
    }

    /// The price is the one prominent control: a glass button that opens the evidence behind it. Without
    /// evidence to open it is a reading on clear glass, never dressed as a button.
    @ViewBuilder private func price(_ amt: Double, now: Date) -> some View {
        let action: (() -> Void)? = onWhy ?? {
            guard let onDrill, hasBidReading, item.kind == .live else { return nil }
            return { onDrill(ExploreCardDrill(kind: .bid, item: item)) }
        }()
        let shape: ButtonBorderShape = rail?.hasBand == true ? .roundedRectangle(radius: 20) : .capsule
        if let action {
            Button {
                Haptics.drill(depth: 1)
                action()
            } label: {
                priceContent(amt, tappable: true, now: now)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(shape)
            .glassEffectID("price", in: glass)
            .glassEffectTransition(.matchedGeometry)
            .accessibilityHint(Text("Shows the evidence behind this price."))
        } else {
            priceContent(amt, tappable: false, now: now)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassEffect(.clear, in: rail?.hasBand == true ? AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) : AnyShape(Capsule()))
                .glassEffectID("price", in: glass)
                .glassEffectTransition(.matchedGeometry)
        }
    }

    private func priceContent(_ amt: Double, tappable: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(ExploreCardOverlay.priceLabel(item: item, now: now))
                    .font(.nukePill)
                    .foregroundStyle(.secondary)
                if tappable {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
            }
            if let rail {
                ExplorePriceRailView(item: item, rail: rail, showsLabel: false, onGlass: true)
            } else {
                Text(LiveBoardView.bidNumber(amt)).font(.nukeBigNumber).foregroundStyle(.primary)
            }
        }
        .frame(minHeight: NukeSize.minTap)
        .multilineTextAlignment(.leading)
    }

    /// Only the real end: time left to it, never how long the auction runs. Red only in the last hour, when
    /// it is the thing to know; otherwise it reads in the system ink like everything else on the glass.
    @ViewBuilder private func clock(ends: Date, now: Date) -> some View {
        let text = item.liveStatusUnavailable ? "Status unavailable" : ExploreClock.text(ends: ends, now: now)
        let urgent = !item.liveStatusUnavailable && ends.timeIntervalSince(now) < 3600
        let label = Label(text, systemImage: "clock")
            .font(.nukePill.monospacedDigit())
            .foregroundStyle(urgent ? AnyShapeStyle(Color.red) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .frame(minHeight: 30)
        if let onDrill, !item.liveStatusUnavailable {
            Button {
                Haptics.drill(depth: 1)
                onDrill(ExploreCardDrill(kind: .clock, item: item))
            } label: { label }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .glassEffectID("clock", in: glass)
            .glassEffectTransition(.matchedGeometry)
            .accessibilityLabel(Text(ExploreCardDrill.accessibilityLabel(.clock, item: item, now: Date())))
            .accessibilityHint(Text(ExploreCardDrill.accessibilityHint(.clock)))
            .accessibilityValue(Text(text))
        } else {
            label
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glassEffect(.clear, in: .capsule)
                .glassEffectID("clock", in: glass)
                .glassEffectTransition(.matchedGeometry)
        }
    }
}

// MARK: Under the photo

/// One symbol per kind of page; the one you are on sits under a glass lens that morphs to the next kind
/// (the tab-bar lens). The tray is a plain system fill so the lens is the only glass. A tap jumps to that kind.
@available(iOS 26, *)
struct ExploreGlassPageKinds: View {
    let kinds: [ExplorePageKind]
    let selected: ExplorePageKind
    let onPick: (ExplorePageKind) -> Void

    @Namespace private var lens

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(kinds, id: \.rawValue) { kind in
                    Button {
                        guard kind != selected else { return }
                        onPick(kind)
                    } label: {
                        Image(systemName: Self.symbol(kind))
                            .font(.body.weight(kind == selected ? .semibold : .regular))
                            .foregroundStyle(kind == selected ? .primary : .secondary)
                            .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background {
                        if kind == selected {
                            Capsule().fill(.clear)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .glassEffectID("lens", in: lens)
                                .padding(3)
                        }
                    }
                    .accessibilityLabel(Text(Self.name(kind)))
                    .accessibilityAddTraits(kind == selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .animation(ExploreGlassMotion.curve, value: selected)
        .sensoryFeedback(.selection, trigger: selected)
    }

    static func symbol(_ kind: ExplorePageKind) -> String {
        switch kind {
        case .photos: return "photo.on.rectangle"
        case .location: return "map"
        case .analytics: return "clock"
        case .listing: return "arrow.up.right.square"
        }
    }

    static func name(_ kind: ExplorePageKind) -> String {
        switch kind {
        case .photos: return "Photos"
        case .location: return "Map"
        case .analytics: return "Listing clock"
        case .listing: return "Open listing"
        }
    }
}

/// The card's actions as one glass capsule toolbar of plain buttons (glass is the capsule, never each button).
@available(iOS 26, *)
struct ExploreGlassToolbar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, NukeSpace.xs)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

#if DEBUG
#Preview("Glass layer over a photo") {
    ZStack {
        Color(.systemTeal)
        ExploreGlassPageKinds(kinds: [.photos, .location, .listing], selected: .photos) { _ in }
            .padding()
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
    .frame(height: 320)
}
#endif
