// DesignSystem.swift — the small shared kit every polished screen draws from.
//
// One spacing scale, one corner-radius scale, a handful of type styles, the one vehicle card
// (`NukeVehicleCard`: feed / board / tile / row, plus `NukeLiveStrip`), shimmer skeletons for loading, and a friendly empty state. The goal is the
// "wife test": a first-time, non-technical person can look at a screen and know what it is
// and what to tap, with photos leading and as little text as the facts allow.
//
// Rules this kit keeps (and callers must keep):
//   • It only DISPLAYS values the record carries. A missing value is hidden, never estimated
//     (`NukeDisplay.money` / `.text` return nil for blank or zero-as-unknown input).
//   • Every tappable thing is at least `NukeSize.minTap` points tall.
//   • Motion respects Reduce Motion (shimmer holds still).

import SwiftUI
import UIKit

// MARK: Spacing, radius, size

/// The spacing scale. Use these instead of one-off numbers.
enum NukeSpace {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// The corner-radius scale.
/// The activity heat ramp, from the web's `--heat-0` … `--heat-6` tokens (unified-design-system.css), light and
/// dark. Level 0 is a day that happened with nothing recorded; the garage's day squares use 3 … 6.
enum HeatRamp {
    private static let light: [UInt32] = [0xebedf0, 0xd9f99d, 0xa7f3d0, 0x34d399, 0x059669, 0x047857, 0x065f46]
    /// Dark mode: heat-0 is #2d2d30, the rest rgba(22, 130, 93, alpha).
    private static let darkAlpha: [CGFloat] = [1, 0.18, 0.30, 0.44, 0.62, 0.78, 0.92]

    static func color(_ level: Int) -> Color {
        let i = max(0, min(6, level))
        return Color(UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return i == 0 ? UIColor(red: 0x2d / 255, green: 0x2d / 255, blue: 0x30 / 255, alpha: 1)
                    : UIColor(red: 22 / 255, green: 130 / 255, blue: 93 / 255, alpha: darkAlpha[i])
            }
            let v = light[i]
            return UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: 1)
        })
    }
}

enum NukeRadius {
    /// Small chips and thumbnails.
    static let small: CGFloat = 10
    /// Cards and grouped panels.
    static let card: CGFloat = 16
    /// Large hero photos.
    static let hero: CGFloat = 22
}

enum NukeSize {
    /// Apple's minimum comfortable tap target.
    static let minTap: CGFloat = 44
    /// Width ÷ height of a hero card's photo: tall enough that the car fills the screen.
    static let heroPhotoAspect: CGFloat = 5.0 / 4.0
}

// MARK: Type styles

extension Font {
    /// A big friendly headline on a hero photo or an empty state.
    static var nukeHeadline: Font { .system(.title3, design: .rounded).weight(.bold) }
    /// A card title.
    static var nukeCardTitle: Font { .system(.headline, design: .rounded) }
    /// A big number, e.g. a price on a photo.
    static var nukeBigNumber: Font { .system(size: 28, weight: .bold, design: .rounded).monospacedDigit() }
    /// Supporting line under a title.
    static var nukeDetail: Font { .subheadline }
    /// Tiny label on a pill.
    static var nukePill: Font { .system(.caption, design: .rounded).weight(.semibold) }
}

// MARK: Display helpers (pure, unit-tested)

/// Turns record values into display text without ever inventing one.
enum NukeDisplay {
    /// The trimmed text, or nil when it is missing or blank. A blank never renders as a placeholder.
    static func text(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// Joins only the parts that exist.
    static func joined(_ parts: [String?], separator: String = " · ") -> String? {
        let present = parts.compactMap(text)
        return present.isEmpty ? nil : present.joined(separator: separator)
    }

    /// "$12,500", or nil for a missing or non-positive amount (a zero price is "not recorded", not "free").
    static func money(_ amount: Double?) -> String? {
        guard let amount, amount > 0, amount.isFinite else { return nil }
        return "$" + Int(amount.rounded()).formatted()
    }

    /// "1 photo" / "12 photos".
    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n.formatted()) " + (n == 1 ? singular : (plural ?? singular + "s"))
    }

    /// The title without the year and make a wordmark line already shows: "2027 Chevrolet Corvette ZR1X" with
    /// year 2027 and make "CHEVROLET" reads "Corvette ZR1X". A leading year is dropped only when it is `year`; the
    /// make is matched case-insensitively and word by word, with a space and a hyphen treated alike, so
    /// "Mercedes-Benz", "Mercedes Benz" and "Land Rover" match. Anything that does not match is left alone, and a
    /// title that would be left empty comes back whole.
    static func modelTitle(_ title: String, year: Int?, make: String?) -> String {
        let separators: Set<Character> = [" ", "-", "\u{00A0}"]
        var rest = Substring(title.trimmingCharacters(in: .whitespacesAndNewlines))
        func dropSeparators(_ s: Substring) -> Substring { s.drop(while: { separators.contains($0) || $0 == "," }) }
        /// `rest` with `words` (already split) removed from its front, or nil when they are not its first words.
        func dropWords(_ words: [String], from s: Substring) -> Substring? {
            var cursor = s
            for (n, word) in words.enumerated() {
                if n > 0 {
                    guard let first = cursor.first, separators.contains(first) else { return nil }
                    cursor = cursor.drop(while: { separators.contains($0) })
                }
                guard cursor.count >= word.count,
                      cursor.prefix(word.count).compare(word, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                else { return nil }
                cursor = cursor.dropFirst(word.count)
            }
            // The match must end on a word boundary ("Ford" is not the front of "Fordson").
            if let next = cursor.first, !separators.contains(next), next != "," { return nil }
            return cursor
        }
        if let year, let after = dropWords([String(year)], from: rest) {
            rest = dropSeparators(after)
        }
        if let make = text(make) {
            let words = make.split(whereSeparator: { separators.contains($0) }).map(String.init)
            if !words.isEmpty, let after = dropWords(words, from: rest) {
                rest = dropSeparators(after)
            }
        }
        let model = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? title : model
    }

    /// "1973 Ford Mustang" from the parts that exist, in the casing the record carries.
    static func vehicleName(year: Int?, make: String?, model: String?) -> String? {
        joined([year.map { String($0) }, make, model], separator: " ")
    }
}

// MARK: Shimmer skeletons

/// A soft highlight sweeping across a placeholder so loading reads as alive, not stuck.
struct NukeShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.32), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.55)
                            .offset(x: -geo.size.width * 0.55 + phase * geo.size.width * 1.55)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipped()
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) { phase = 1 }
            }
            // A repeat-forever animation keeps the render server busy until it is replaced: end it offscreen.
            .onDisappear {
                var stop = Transaction()
                stop.disablesAnimations = true
                withTransaction(stop) { phase = 0 }
            }
    }
}

extension View {
    /// Shimmer for a loading placeholder.
    func nukeShimmer() -> some View { modifier(NukeShimmer()) }

    /// The standard card surface: solid, one corner radius, no hard edges. Content is never Liquid Glass (owner,
    /// 2026-12-30: "solid rows for content; glass only on buttons and bars"; docs/design/NATIVE_FIRST.md rule 3).
    func nukeSurface(radius: CGFloat = NukeRadius.card) -> some View {
        background(Color(.secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The ground under a reading, a mark or a status word that sits on a photo or a chart: Apple's standard
    /// content material, not glass. `onPhoto` holds it dark, for text the caller draws in white.
    func nukePlate<S: Shape>(in shape: S, onPhoto: Bool = false) -> some View {
        background {
            if onPhoto {
                shape.fill(.regularMaterial).environment(\.colorScheme, .dark)
            } else {
                shape.fill(.regularMaterial)
            }
        }
    }
}

/// A rounded grey block that shimmers.
struct NukeSkeletonBlock: View {
    var height: CGFloat? = nil
    var radius: CGFloat = NukeRadius.small

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color(.tertiarySystemFill))
            .frame(height: height)
            .nukeShimmer()
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A loading stand-in shaped like a feed-size `NukeVehicleCard`: a big photo and two lines of text.
struct NukeHeroCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            NukeSkeletonBlock(radius: NukeRadius.hero)
                .aspectRatio(NukeSize.heroPhotoAspect, contentMode: .fit)
            NukeSkeletonBlock(height: 18).frame(maxWidth: 240)
            NukeSkeletonBlock(height: 12).frame(maxWidth: 160)
        }
        .padding(.horizontal, NukeSpace.lg)
    }
}

/// A few skeleton cards with one plain sentence, for a screen's first load.
struct NukeFeedSkeleton: View {
    let message: String
    var cards = 3

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.xl) {
                Text(message)
                    .font(.nukeDetail).foregroundStyle(.secondary)
                    .padding(.horizontal, NukeSpace.lg)
                ForEach(0..<cards, id: \.self) { _ in NukeHeroCardSkeleton() }
            }
            .padding(.top, NukeSpace.lg)
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
    }
}

/// Skeleton rows for list screens (Work, Profile).
struct NukeRowSkeleton: View {
    var body: some View {
        HStack(spacing: NukeSpace.md) {
            NukeSkeletonBlock(radius: NukeRadius.small).frame(width: 72, height: 54)
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                NukeSkeletonBlock(height: 14).frame(maxWidth: 200)
                NukeSkeletonBlock(height: 10).frame(maxWidth: 120)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, NukeSpace.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

// MARK: Empty and error states

/// A friendly "nothing here" or "something went wrong" screen: an icon, one plain headline,
/// one sentence, and at most one clearly labelled button.
struct NukeEmptyState: View {
    let icon: String
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: NukeSpace.md) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.secondary)
                .padding(.bottom, NukeSpace.xs)
            Text(title)
                .font(.nukeHeadline)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.nukeDetail).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(NukePrimaryButtonStyle())
                    .padding(.top, NukeSpace.sm)
            }
        }
        .padding(NukeSpace.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The standard "a read failed" state: one friendly sentence and a Try again button. Use this
/// wherever a load throws, instead of an empty screen or a silent `try?`.
struct NukeLoadFailed: View {
    var title = "We couldn't load this"
    var message: String? = "Check your connection and try again."
    let retry: () -> Void

    var body: some View {
        NukeEmptyState(icon: "wifi.exclamationmark", title: title, message: message,
                       actionTitle: "Try again", action: retry)
    }
}

/// The one main button style: full-height tap target, rounded, accent fill.
struct NukePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, design: .rounded).weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, NukeSpace.xl)
            .frame(minHeight: NukeSize.minTap + 4)
            .background(Color.accentColor, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// A quieter button for a second action.
struct NukeSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, design: .rounded).weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, NukeSpace.xl)
            .frame(minHeight: NukeSize.minTap)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// The quietest button: a small grey capsule with accent text, still a full 44-pt target, with a
/// slight press-in so it feels tactile. For actions under content (Follow, Comment) that should not
/// outshout the photos and the price.
struct NukeQuietButtonStyle: ButtonStyle {
    /// Narrower where several share one line.
    var inset: CGFloat = NukeSpace.lg

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, inset)
            .frame(minHeight: NukeSize.minTap)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

// MARK: Pills

/// A small rounded label ("Bring a Trailer", "No reserve").
struct NukePill: View {
    let text: String
    var icon: String? = nil
    var onPhoto = false
    /// Overrides the text and icon color (Explore's time left is red); nil keeps white on a photo, secondary elsewhere.
    var textColor: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
            Text(text).lineLimit(1)
        }
        .font(.nukePill)
        .foregroundStyle(textColor ?? (onPhoto ? Color.white : Color.secondary))
        .padding(.horizontal, NukeSpace.sm + 2).padding(.vertical, 5)
        .background {
            if onPhoto { Capsule().fill(.ultraThinMaterial) } else { Capsule().fill(Color(.tertiarySystemFill)) }
        }
    }
}

/// An organization's own logo, floating straight on whatever it sits on: no plate, fill or border of its own. The
/// artwork is the organization's set (organization_marks, bundled as OrgMark-*), so the system draws the light or the
/// dark version by itself. A house whose only artwork is an app-icon tile prints its name, because a tile inside a
/// control is a button inside a button (organization_mark_placements). VoiceOver reads the source's name.
struct NukeSourceLogo: View {
    let url: URL
    let name: String
    /// The line the logo stands in. A long wordmark is drawn lower than a compact emblem, so both carry the same weight.
    var height: CGFloat = 26
    /// The most width it may take; a longer mark shrinks to it.
    var maxWidth: CGFloat = 132
    /// The surface it is printed on when that is not the screen's own (a photo, a printed card).
    var ground: ColorScheme? = nil

    var body: some View {
        Group {
            if let bundled = Self.bundledMark(url: url, name: name) {
                let size = Self.size(aspect: bundled.size.width / max(bundled.size.height, 1), line: height, maxWidth: maxWidth)
                Self.image(url).resizable().scaledToFit().frame(width: size.width, height: size.height)
            } else if Self.isHosted(url) {
                Text(name).lineLimit(1)
            } else {
                CachedAsyncImage(url: url, maxPixel: 160) { image in
                    image.resizable().scaledToFit().frame(height: height * 0.92)
                } placeholder: {
                    Text(name).lineLimit(1)
                }
            }
        }
        .frame(minHeight: height)
        .modifier(NukeLogoGround(scheme: ground))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
    }

    /// Equal weight by area: an emblem fills the line, a 5:1 wordmark takes about two thirds of it.
    static func size(aspect: CGFloat, line: CGFloat, maxWidth: CGFloat) -> CGSize {
        let ratio = max(aspect, 0.1)
        let tall = min(line * 0.92, line * 1.5 / ratio.squareRoot(), maxWidth / ratio)
        return CGSize(width: tall * ratio, height: tall)
    }

    static func bundledMark(url: URL, name: String) -> UIImage? {
        if let own = VehicleFirstScreen.sourceMarkURL(label: name), own != url { return nil }
        return isHosted(url) ? UIImage(named: asset(url)) : nil
    }

    private static func isHosted(_ url: URL) -> Bool { url.host == "nuke.ag" && url.path.hasPrefix("/source-logos/") }
    /// One copy of eBay's file is hosted under the source's slug.
    private static func asset(_ url: URL) -> String {
        let file = url.deletingPathExtension().lastPathComponent
        return "OrgMark-" + (file == "ebay_motors" ? "ebay-motors" : file)
    }
    private static func image(_ url: URL) -> Image { Image(asset(url)) }
}

/// The Bend, Nuke's own mark: a still of the icon's marble. It floats wherever it stands, with no plate or ring behind it.
struct NukeMarble: View {
    let size: CGFloat
    var body: some View {
        Image("NukeMarble").resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel("Nuke")
    }
}

/// Holds a logo to its surface's own ground; nil follows the screen.
private struct NukeLogoGround: ViewModifier {
    let scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}

// MARK: Photos

private struct NukePhotoWholeSubjectKey: EnvironmentKey { static let defaultValue = false }
private struct NukePhotoMatteKey: EnvironmentKey { static let defaultValue: Color? = nil }
private struct NukePhotoInsetKey: EnvironmentKey { static let defaultValue = EdgeInsets() }
extension EnvironmentValues {
    /// Card art (card_zone_doctrine 'art', photo_fit = 'fit'): the whole photo is drawn inside its box, centred, and
    /// the card stock shows in what is left over. Nothing is cut off the car, whichever way the photo is longer than
    /// the window. Off (everywhere outside a trading card), a photo fills its box.
    var nukePhotoWholeSubject: Bool {
        get { self[NukePhotoWholeSubjectKey.self] }
        set { self[NukePhotoWholeSubjectKey.self] = newValue }
    }
    /// The stock a fitted photo sits on (the card frame's own); nil leaves the photo's plain ground.
    var nukePhotoMatte: Color? {
        get { self[NukePhotoMatteKey.self] }
        set { self[NukePhotoMatteKey.self] = newValue }
    }
    /// How far a card frame's own parts reach in over the photo's box (a bevel, a name plate, a slanted foot). A
    /// whole-subject photo is drawn inside what is left, while its box, and so the stock and the foil printed over
    /// it, still span the whole window. Zero everywhere else.
    var nukePhotoInset: EdgeInsets {
        get { self[NukePhotoInsetKey.self] }
        set { self[NukePhotoInsetKey.self] = newValue }
    }
}

/// Honor the art zone's photo_fit inside the frame's open area. An aspect ratio alone
/// cannot establish that cropping a photo will keep the whole vehicle.
enum NukePhotoFit {
    /// `shot` and `box` are width over height.
    static func fits(whole: Bool, shot: CGFloat, box: CGFloat) -> Bool {
        whole && shot.isFinite && box.isFinite && shot > 0 && box > 0
    }

    /// The part of a box a frame leaves open. An inset that would leave nothing is ignored.
    static func open(_ size: CGSize, inset: EdgeInsets) -> CGSize {
        let w = size.width - inset.leading - inset.trailing, h = size.height - inset.top - inset.bottom
        return w > 1 && h > 1 ? CGSize(width: w, height: h) : size
    }
}

/// A cached photo that fills its frame. A failed read is not left shimmering
/// forever; a later appearance retries it, and a different URL starts fresh.
struct NukePhoto: View {
    let url: URL?
    var maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel
    var emptyIcon = "car.side"
    @State private var image: UIImage?
    @Environment(\.nukePhotoWholeSubject) private var wholeSubject
    @Environment(\.nukePhotoMatte) private var matte
    @Environment(\.nukePhotoInset) private var inset
    @State private var loadedURL: URL?
    @State private var failedURL: URL?

    /// Set by `init(still:)`: a photo already in memory, drawn the same way and never read.
    private var still: UIImage? = nil
    private var isStill = false

    private var onFailure: (@MainActor () -> Void)?

    init(url: URL?, maxPixel: CGFloat = RemoteImageCache.defaultMaxPixel, emptyIcon: String = "car.side",
         onFailure: (@MainActor () -> Void)? = nil) {
        self.url = url; self.maxPixel = maxPixel; self.emptyIcon = emptyIcon
        self.onFailure = onFailure
        let cached = url.flatMap { RemoteImageCache.shared.cached($0, maxPixel: maxPixel) }
        _image = State(initialValue: cached)
        _loadedURL = State(initialValue: cached == nil ? nil : url)
    }

    /// A photo already decoded (share cards drawn with ImageRenderer, which cannot wait on a read). Same
    /// fill-and-clip box as a URL photo; nil shows the empty icon.
    init(still: UIImage?, emptyIcon: String = "car.side") {
        self.url = nil; self.emptyIcon = emptyIcon
        self.still = still; self.isStill = true
    }

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if isStill {
                    if let still {
                        Image(uiImage: still).resizable().scaledToFill()
                    } else {
                        Image(systemName: emptyIcon).font(.largeTitle).foregroundStyle(.tertiary)
                    }
                } else if let url, loadedURL == url, let image {
                    GeometryReader { g in
                        // What the frame leaves open of the box; the whole box when the photo need not be whole.
                        let open = wholeSubject ? NukePhotoFit.open(g.size, inset: inset) : g.size
                        let edges = open == g.size ? EdgeInsets() : inset
                        let shot = image.size.width / max(image.size.height, 1)
                        ZStack {
                            // The card's stock across the whole box, then the photo in the open part of it.
                            if wholeSubject, let matte { matte }
                            let box = open.width / max(open.height, 1)
                            if NukePhotoFit.fits(whole: wholeSubject, shot: shot, box: box) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .frame(width: open.width, height: open.height).padding(edges)
                            } else {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: open.width, height: open.height).clipped().padding(edges)
                            }
                        }
                        .frame(width: g.size.width, height: g.size.height)
                    }
                    .accessibilityLabel("Photo")
                    .accessibilityIdentifier("nuke-photo-loaded")
                } else if url == nil {
                    Image(systemName: emptyIcon).font(.largeTitle).foregroundStyle(.tertiary)
                } else if failedURL == url {
                    ViewThatFits(in: [.horizontal, .vertical]) {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.exclamationmark").font(.title2)
                            Text("Photo unavailable").font(.caption).lineLimit(2)
                        }
                        .padding(4)
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.body)
                            .accessibilityLabel("Photo unavailable")
                    }
                    .foregroundStyle(.secondary)
                } else {
                    Color(.tertiarySystemFill).nukeShimmer()
                }
            }
            .clipped()
            .task(id: url) {
                guard !isStill else { return }
                guard let requested = url else { image = nil; loadedURL = nil; failedURL = nil; return }
                if let cached = RemoteImageCache.shared.cached(requested, maxPixel: maxPixel) {
                    image = cached; loadedURL = requested; failedURL = nil; return
                }
                image = nil; loadedURL = nil; failedURL = nil
                let result = await RemoteImageCache.shared.image(requested, maxPixel: maxPixel)
                guard !Task.isCancelled else { return }
                if let result { image = result; loadedURL = requested }
                else {
                    failedURL = requested
                    onFailure?()
                }
            }
    }
}

// MARK: Vehicle card

/// The one vehicle card's four sizes. Every screen that shows a car as a card, a tile or a row draws it with
/// `NukeVehicleCard`; the size picks the layout, the caller's footer adds only what that screen knows.
///   • feed  — Explore: the caller's pager (photos, map, listing) over the name; the price lives on the pager.
///   • board — a full-width 4:3 photo, the name under it, a small price beside its label, then the board's facts
///             (auctions: countdown, comps, finish; sales: location, mileage, seen, ask-vs-comps).
///   • tile  — two- or three-up grids: a 4:3 photo with an optional status badge, the name under it.
///   • row   — lists: a 4:3 thumbnail with the name and detail beside it.
///   • searchResult — compact result with a still thumbnail, recorded identity and match evidence.
///   • searchRecord — the full-size identity within a single search match.
enum NukeVehicleCardSize: Equatable {
    case feed, board, tile, row, searchResult, searchRecord
}

/// A price and the word that says what it is ("Asking", "Sold", "Bid"). A price is never shown on its own and
/// never large: it sits at body-detail size next to its label.
struct NukeCardPrice: Equatable {
    let label: String
    let amount: String

    /// nil when the amount is missing or not positive (a zero is "not recorded", not "free").
    init?(_ label: String, _ amount: Double?) {
        guard let text = NukeDisplay.money(amount) else { return nil }
        self.label = label; self.amount = text
    }

    init(label: String, amount: String) {
        self.label = label; self.amount = amount
    }
}

/// A status word on a tile's photo (the seller grid's SOLD / LIVE / NOT SOLD). Glass, tinted by the caller's
/// system color, never a hand-rolled fill.
struct NukeCardBadge: Equatable {
    let text: String
    var tint: Color = .gray
}

/// The small price line: the label in secondary, the amount in primary, both at subheadline size.
struct NukeCardPriceLine: View {
    let price: NukeCardPrice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NukeSpace.xs) {
            Text(price.label).foregroundStyle(.secondary)
            Text(price.amount).fontWeight(.semibold).monospacedDigit().foregroundStyle(.primary)
        }
        .font(.subheadline)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The canonical vehicle card. The name is always under (or, in a row, beside) the photo, never on it. Values the
/// record does not carry are left out, never estimated.
struct NukeVehicleCard<Footer: View>: View {
    let size: NukeVehicleCardSize
    var photoURL: URL? = nil
    var maxPixel: CGFloat? = nil
    let name: String
    /// The identity line, at any size: the year and the make's bundled wordmark (its name when there is no asset).
    /// When either is set, the shown title drops a leading year and make (`NukeDisplay.modelTitle`).
    var year: Int? = nil
    var make: String? = nil
    var model: String? = nil
    var detail: String? = nil
    var price: NukeCardPrice? = nil
    var badge: NukeCardBadge? = nil
    /// The car, for its foil (vehicle_card_foil: set by era, ink by make, cut by model, parallel by cited
    /// scarcity). Nil draws the photo plain.
    var vehicleId: String? = nil
    /// Starlight over the foil while the lot is open (`CardFoilLive.strength`).
    var live: Double? = nil
    var showsChevron = false
    /// Discovery tiles keep the full recorded model readable at larger type.
    var expandsIdentity = false
    /// Feed and board: print the listing's claims under the price (seller, title, cylinders; NukeCardClaims), each
    /// opening its zone panel. Needs `vehicleId`.
    var showsClaims = false
    /// Replaces the photo (Explore's pager, a garage reel). The caller sizes and clips it.
    var media: AnyView? = nil
    /// A tap on the name block; the media keeps its own taps.
    var onOpen: (() -> Void)? = nil
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        switch size {
        case .feed: feedBody
        case .board: boardBody
        case .tile: tileBody
        case .row: rowBody
        case .searchResult:
            NukeSearchResultFrame(photoURL: photoURL, maxPixel: maxPixel ?? 300) { nameBlock }
        case .searchRecord: nameBlock
        }
    }

    // MARK: Sizes

    private var feedBody: some View {
        VStack(alignment: .leading, spacing: NukeSpace.md) {
            mediaOrPhoto(aspect: NukeSize.heroPhotoAspect, radius: NukeRadius.hero, pixels: 1280)
            nameBlock.padding(.horizontal, NukeSpace.xs)
        }
    }

    private var boardBody: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm + 2) {
            mediaOrPhoto(aspect: 4.0 / 3.0, radius: 0, pixels: 1280)
            nameBlock
                .padding(.horizontal, NukeSpace.lg)
                .padding(.bottom, NukeSpace.lg)
        }
        .accessibilityElement(children: .contain)
    }

    private var tileBody: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            mediaOrPhoto(aspect: 4.0 / 3.0, radius: NukeRadius.card, pixels: 640)
                .overlay(alignment: .topLeading) {
                    if let badge { NukeCardBadgeView(badge: badge).padding(NukeSpace.sm - 2) }
                }
            nameBlock.padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var rowBody: some View {
        HStack(alignment: .top, spacing: NukeSpace.md) {
            NukeFoilPhoto(url: photoURL, maxPixel: maxPixel ?? 480, vehicleId: vehicleId, live: live, moves: false)
                .frame(width: 88, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
            nameBlock
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(maxHeight: 66)
            }
        }
        .frame(minHeight: NukeSize.minTap)
        .contentShape(Rectangle())
    }

    // MARK: Parts

    @ViewBuilder private func mediaOrPhoto(aspect: CGFloat, radius: CGFloat, pixels: CGFloat) -> some View {
        if let media {
            media
        } else {
            Color(.secondarySystemFill)
                .frame(maxWidth: .infinity)
                .aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    NukeFoilPhoto(url: photoURL, maxPixel: maxPixel ?? pixels, vehicleId: vehicleId, live: live,
                                  moves: size != .tile)
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private var nameFont: Font {
        switch size {
        case .feed: return .nukeCardTitle
        case .board, .row, .searchResult: return .headline
        case .tile: return .subheadline.weight(.semibold)
        case .searchRecord: return .largeTitle.weight(.heavy)
        }
    }

    private var detailFont: Font { size == .tile ? .caption : .nukeDetail }

    /// The year-and-wordmark line shows whenever the caller passes a year or a make, at every size.
    private var showsIdentity: Bool { year != nil || NukeDisplay.text(make) != nil }

    /// The title with the year and make the identity line already shows removed ("repeat data is nasty").
    private var shownName: String {
        showsIdentity ? NukeDisplay.modelTitle(name, year: year, make: make) : name
    }

    @ViewBuilder private func identityParts(artwork: VehicleIdentityArtwork?) -> some View {
        if let year {
            Text(String(year)).font(size == .searchRecord ? .headline.monospacedDigit() :
                                    size == .feed ? .nukeCardTitle : nameFont)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }
        if let make = NukeDisplay.text(make) {
            MakeIdentityView(make: make, year: year, height: size == .feed || size == .board || size == .searchRecord ? 20 : 16,
                             maxWidth: size == .searchResult ? 96 : 140, artwork: artwork?.make,
                             allowsBundledFallback: artwork?.allowsBundledMake ?? true)
        }
    }

    @ViewBuilder private var nameBlock: some View {
        if let year, let make = NukeDisplay.text(make), let model = NukeDisplay.text(model) {
            if let vehicleId {
                VehicleIdentityArtworkReader(subject: .init(vehicleID: vehicleId, year: year, make: make, model: model),
                                             batch: true) { artwork in
                    nameBlock(artwork: artwork)
                }
            } else {
                nameBlock(artwork: .catalogue(year: year, make: make, model: model))
            }
        } else {
            nameBlock(artwork: .textOnly)
        }
    }

    private func nameBlock(artwork: VehicleIdentityArtwork?) -> some View {
        VStack(alignment: .leading, spacing: size == .tile || size == .searchRecord ? 2 : NukeSpace.xs) {
            if showsIdentity {
                Group {
                    if expandsIdentity || size == .searchResult || size == .searchRecord {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: NukeSpace.sm) { identityParts(artwork: artwork) }.fixedSize()
                            VStack(alignment: .leading, spacing: 2) { identityParts(artwork: artwork) }
                        }
                    } else {
                        HStack(alignment: .center, spacing: NukeSpace.sm) { identityParts(artwork: artwork) }
                    }
                }
                .accessibilityHidden(true)
            }
            // A Text, so VoiceOver and UI tests that look up staticTexts[name] find it. When the identity line
            // already shows the year and make, the title shows only the rest (model and trim) and VoiceOver
            // still reads the whole name.
            Group {
                if let model, let mark = artwork?.model {
                    VehicleModelIdentityView(model: model, artwork: mark, height: size == .searchRecord ? 32 : 20,
                                             maxWidth: size == .searchResult ? 145 : 200, title: shownName)
                } else {
                    Text(shownName)
                }
            }
                .font(nameFont)
                .foregroundStyle(.primary)
                .lineLimit(expandsIdentity || size == .searchResult || size == .searchRecord ? nil : 2)
                .fixedSize(horizontal: false, vertical: expandsIdentity)
                .multilineTextAlignment(.leading)
                .accessibilityLabel(Text(name))
            if let detail = NukeDisplay.text(detail) {
                Text(detail)
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(size == .tile ? 1 : 2)
            }
            if let price { NukeCardPriceLine(price: price) }
            if showsClaims, size == .feed || size == .board, let vehicleId { NukeCardClaims(vehicleId: vehicleId) }
            footer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NukeOpenTap(action: onOpen))
    }
}

/// A tap only when there is something to open, so a card inside a NavigationLink or Button keeps the link's tap.
private struct NukeOpenTap: ViewModifier {
    let action: (() -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        if let action {
            content.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            content
        }
    }
}

extension NukeVehicleCard where Footer == EmptyView {
    init(size: NukeVehicleCardSize, photoURL: URL? = nil, maxPixel: CGFloat? = nil, name: String,
         year: Int? = nil, make: String? = nil, model: String? = nil, detail: String? = nil, price: NukeCardPrice? = nil,
         badge: NukeCardBadge? = nil, vehicleId: String? = nil, live: Double? = nil, showsChevron: Bool = false,
         media: AnyView? = nil) {
        // No closure parameter here, so a trailing closure always means the footer.
        self.init(size: size, photoURL: photoURL, maxPixel: maxPixel, name: name, year: year, make: make, model: model,
                  detail: detail, price: price, badge: badge, vehicleId: vehicleId, live: live,
                  showsChevron: showsChevron, media: media,
                  onOpen: nil, footer: { EmptyView() })
    }
}

/// A tile's status word on the photo: a solid capsule in the caller's system color.
struct NukeCardBadgeView: View {
    let badge: NukeCardBadge

    var body: some View {
        Text(badge.text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, NukeSpace.sm - 2).padding(.vertical, 2)
            .background(badge.tint, in: .capsule)
    }
}

// MARK: Live strip

/// The live strip that composes onto any vehicle card or row: LIVE NOW and the source mark, the current bid
/// beside its label with the countdown, then comment / view / watcher counts, the as-of clock and evidence ids when
/// known. With `showsBuyers` (owner surfaces: the profile's Live now and the vehicle page) it adds the
/// possible-buyers and in-market-buyers lists. The bid stays small, next to "Current bid".
struct NukeLiveStrip: View {
    let listing: LiveListing
    var title: String? = nil
    var showsBuyers = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: NukeSpace.xs) {
                header
                if let title = NukeDisplay.text(title) {
                    Text(title).font(.nukeCardTitle).foregroundStyle(.primary).lineLimit(2)
                }
                facts(now: ctx.date)
                if showsBuyers {
                    if !listing.possibleBuyers.isEmpty {
                        PossibleBuyersList(rows: listing.possibleBuyers)
                    }
                    if !listing.inMarketBuyers.isEmpty {
                        InMarketBuyersList(rows: listing.inMarketBuyers)
                    }
                    if !listing.commentAnswers.isEmpty {
                        CommentsToAnswerList(items: listing.commentAnswers, vehicleId: listing.liveVehicleId ?? listing.garageVehicleId)
                    }
                }
            }
        }
        // With the buyer lists each row stays its own element; the plain strip reads as one sentence.
        .accessibilityElement(children: showsBuyers ? .contain : .combine)
        .modifier(NukeLiveStripLabel(text: showsBuyers ? nil : Self.spoken(listing, title: title, now: Date())))
    }

    private var header: some View {
        HStack(spacing: NukeSpace.sm) {
            Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.red)
            Text("LIVE NOW").font(.caption2.weight(.heavy)).foregroundStyle(.red)
            VehicleSourceMark(label: listing.sourceMarkLabel)
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func facts(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
            Text("Current bid").font(.subheadline).foregroundStyle(.secondary)
            Text(VehicleLiveBanner.bid(listing.bid))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(listing.bid == nil ? Color.secondary : Color.primary)
            Spacer(minLength: NukeSpace.sm)
            if let ends = listing.endsAt {
                Text(VehicleLiveBanner.countdown(ends, now: now))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
        }
        if let counts = LiveListingResolve.activityLine(listing) {
            Text(counts).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        if let asOf = listing.asOf {
            Text(EventTime.label(asOf, verb: "As of")).font(.caption).foregroundStyle(.secondary)
        }
        if let evidence = LiveListingResolve.evidenceLine(listing.evidence) {
            Text(evidence)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func spoken(_ listing: LiveListing, title: String?, now: Date) -> String {
        var parts = ["Live now", listing.sourceLabel]
        if let title, !title.isEmpty { parts.append(title) }
        parts.append("Current bid \(VehicleLiveBanner.bid(listing.bid))")
        if let ends = listing.endsAt { parts.append(VehicleLiveBanner.countdown(ends, now: now)) }
        if let counts = LiveListingResolve.activityLine(listing) { parts.append(counts) }
        if let asOf = listing.asOf { parts.append(EventTime.label(asOf, verb: "As of")) }
        if !listing.possibleBuyers.isEmpty {
            parts.append("Possible buyers")
            parts.append(contentsOf: listing.possibleBuyers.prefix(8).map {
                "\($0.username), \($0.confidenceLine), \($0.evidence)"
            })
            parts.append(PossibleBuyers.attribution)
        }
        if !listing.inMarketBuyers.isEmpty {
            parts.append("In-market buyers")
            parts.append(contentsOf: listing.inMarketBuyers.prefix(8).map {
                "\($0.username), \($0.confidenceLine), \($0.displayEvidence)"
            })
            parts.append(InMarketBuyers.attribution)
        }
        if let evidence = LiveListingResolve.evidenceLine(listing.evidence) { parts.append(evidence) }
        return parts.joined(separator: ", ")
    }
}

/// The strip's one spoken sentence, only when it reads as a single element.
private struct NukeLiveStripLabel: ViewModifier {
    let text: String?

    @ViewBuilder func body(content: Content) -> some View {
        if let text { content.accessibilityLabel(Text(text)) } else { content }
    }
}

/// A grid of shimmering tiles while a search or filter loads.
struct NukeTileGridSkeleton: View {
    var message: String
    private let columns = [GridItem(.flexible(), spacing: NukeSpace.md), GridItem(.flexible(), spacing: NukeSpace.md)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NukeSpace.md) {
                Text(message).font(.nukeDetail).foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: NukeSpace.lg) {
                    ForEach(0..<6, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: NukeSpace.sm) {
                            NukeSkeletonBlock(radius: NukeRadius.card).aspectRatio(4.0 / 3.0, contentMode: .fit)
                            NukeSkeletonBlock(height: 12).frame(maxWidth: 110)
                        }
                    }
                }
            }
            .padding(NukeSpace.lg)
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
    }
}

