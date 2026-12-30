// Theme.swift — the L'Officiel editorial visual language, ported from the web
// tokens (src/app/globals.css): a light paper base, near-black ink, the house
// red as the SOLE accent, Didot HTF for display and Avenir Next for body —
// rendered over iOS 26 Liquid Glass. Vogue-app editorial meets Apple materials.

import SwiftUI
import UIKit
import CoreText

// ─── Palette (web parity: --background/--foreground/--accent) ────────────────
//
// TWO ROOMS, both first-class. The literal `lofficiel*` constants are the fixed
// paper/ink pigments. The `room*` colors are ADAPTIVE — they flip with the
// environment appearance so the reader is equally at home on paper (#FAFAF8 /
// ink text) and in the ink room (#131312 / paper text). Every `room*` pair is
// picked to clear WCAG AA against its own backdrop in BOTH rooms — no more
// gray-on-gray.

extension Color {
    /// The house red (#DE0017) — the one accent, used sparingly.
    static let lofficielRed = Color(red: 0.871, green: 0.000, blue: 0.090)

    private static func room(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// The reading surface: paper in the light room, ink in the ink room.
    static let roomBackground = room(
        UIColor(red: 0.980, green: 0.980, blue: 0.972, alpha: 1),
        UIColor(red: 0.075, green: 0.075, blue: 0.071, alpha: 1))
    /// Primary type/rules: ink on paper, paper on ink. Always maximal contrast.
    static let roomInk = room(
        UIColor(red: 0.075, green: 0.075, blue: 0.071, alpha: 1),
        UIColor(red: 0.965, green: 0.965, blue: 0.957, alpha: 1))
    /// Secondary type — a true mid that clears AA on its own room's ground
    /// (≈5.3:1 on paper, ≈5.6:1 on ink). Replaces bare `.secondary`, which
    /// muddied to gray-on-gray over glass.
    static let roomInkSoft = room(
        UIColor(red: 0.345, green: 0.345, blue: 0.333, alpha: 1),
        UIColor(red: 0.706, green: 0.706, blue: 0.690, alpha: 1))
    /// Faintest legible tier — captions/counters. Still AA for its 11pt+ use.
    static let roomInkFaint = room(
        UIColor(red: 0.478, green: 0.478, blue: 0.463, alpha: 1),
        UIColor(red: 0.588, green: 0.588, blue: 0.573, alpha: 1))
    /// Hairline rules — a wash of ink/paper that reads without shouting.
    static let roomHairline = room(
        UIColor(red: 0.075, green: 0.075, blue: 0.071, alpha: 0.12),
        UIColor(red: 0.965, green: 0.965, blue: 0.957, alpha: 0.16))
    /// The accent, room-tuned: the print red on paper, the brighter dock red
    /// (#FF2A3F, web parity) on ink so it stays vivid against near-black.
    static let roomRed = room(
        UIColor(red: 0.871, green: 0.000, blue: 0.090, alpha: 1),
        UIColor(red: 1.000, green: 0.165, blue: 0.247, alpha: 1))
}

/// The reader's manual room override, honored app-wide via `.preferredColorScheme`.
enum ReaderRoom: String, CaseIterable {
    case system, light, dark
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
    /// Cycle order for the chrome toggle: system → light → dark → system.
    var next: ReaderRoom {
        switch self {
        case .system: return .light
        case .light:  return .dark
        case .dark:   return .system
        }
    }
    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon.stars"
        }
    }
}

// ─── Didot HTF registration + type ramp ──────────────────────────────────────

enum Typeface {
    /// The bundled Didot's PostScript name (see Resources/Fonts). Registered via
    /// UIAppFonts; this constant is the reference the SwiftUI Font API needs.
    static let didot = "Didot-HTF-M64-Medium"

    /// Ensure registration even if the Info.plist path is missed (belt + braces).
    static func ensureRegistered() {
        guard UIFont(name: didot, size: 12) == nil,
              let url = Bundle.main.url(forResource: "DidotHTF-Medium", withExtension: "ttf")
        else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

extension Font {
    /// Editorial display serif — mastheads, issue titles, big numerals.
    static func didot(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(Typeface.didot, size: size, relativeTo: style)
    }
    /// Body / UI sans — Avenir Next ships with iOS, matching the web body face.
    static func avenir(_ size: CGFloat, _ weight: Font.Weight = .regular,
                       relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("AvenirNext-Regular", size: size, relativeTo: style).weight(weight)
    }
}

// ─── Small editorial primitives ──────────────────────────────────────────────

/// A masthead-style label: Didot, tight, ink. The house's headline voice.
struct Masthead: View {
    let text: String
    var size: CGFloat = 28
    var color: Color = .roomInk
    init(_ text: String, size: CGFloat = 28, color: Color = .roomInk) {
        self.text = text; self.size = size; self.color = color
    }
    var body: some View {
        Text(text).font(.didot(size)).foregroundStyle(color)
    }
}

/// A let-spaced sans eyebrow in the house red — section kickers.
struct Eyebrow: View {
    let text: String
    var color: Color = .roomRed
    init(_ text: String, color: Color = .roomRed) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .font(.avenir(10, .semibold))
            .kerning(1.6)
            .foregroundStyle(color)
    }
}

// ─── The page ───────────────────────────────────────────────────────────────
// A place, a villa and a yacht are set the same way: the picture, the name, one line, then parts between rules. No boxes.

/// The name and the line under it.
struct PageHead: View {
    let title: String
    let line: String
    let id: String
    /// True once the name has scrolled away, for `pageBar`.
    @Binding var passed: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.didot(34, relativeTo: .largeTitle)).foregroundStyle(Color.roomInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier(id)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView(axis: .vertical)).maxY < 0 } action: { passed = $0 }
            if !line.isEmpty {
                Text(line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A part of the page: its red label, a rule, what it holds, and a note in small type.
struct PagePart<Content: View>: View {
    let label: String
    var note: String? = nil
    /// Space between the pieces it holds. Rows bring their own, so theirs is 0.
    var gap: CGFloat = 0
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(label).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
            Divider()
            VStack(alignment: .leading, spacing: gap) { content() }.padding(.top, gap)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 26)
    }
}

/// `LabeledContent` as a row of the page: the name, its value on the right, a rule under them.
struct PageFacts: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                configuration.label.foregroundStyle(.secondary)
                Spacer(minLength: 0)
                configuration.content.multilineTextAlignment(.trailing)
            }.font(.subheadline).padding(.vertical, 12)
            Divider()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The page's one red action, and the last thing in a form opened from it.
struct HouseButton: View {
    let title: String
    var symbol: String? = nil
    var busy = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group { if let symbol { Label(title, systemImage: symbol) } else { Text(title) } }
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().tint(.white) } }
                .font(.avenir(16, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .buttonStyle(.glassProminent).tint(Color.lofficielRed)
    }
}

extension View {
    /// A form that asks the house for something: on the page's paper, so the page behind it never shows through.
    func houseForm() -> some View {
        scrollContentBackground(.hidden).background(Color.roomBackground).presentationBackground(Color.roomBackground)
    }

    /// A form's red action: the whole width, without a card behind it.
    func houseRow() -> some View { listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }

    /// The bar of a page that has a `PageHead`: it says the name once the page no longer does, and sends the page to a friend.
    func pageBar(_ title: String, named: Bool, shares: SharedPage? = nil) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.headline).lineLimit(1).opacity(named ? 1 : 0).accessibilityHidden(!named)
                }
                if let shares {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: shares.url, subject: Text(title), message: Text(shares.line), preview: SharePreview(title)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("page.share")
                    }
                }
            }
    }
}

// ─── THE BADGE CONTRACT (shared primitive) ──────────────────────────────────
//
// "I will show you more. I will not take you away." — click-anxiety-and-trust.md
// §IV. Lifted out of AnalystDock so the island keeps the SAME promise: the
// contract's whole value is that "every badge everywhere behaves identically"
// (ibid., Predictability), and a second surface with its own near-copy would be
// the thing that breaks it. PREDICTABLE (one implementation), REVERSIBLE (tap
// again), ADDITIVE (opens beneath; the parent stays), DEPTH INDICATED (the count
// rides on the badge before the tap).
//
// Tenet 1 — a datum you can't drill is a failure; never a static number.
// Tenet 7 — no accent fill; structure and the 44pt rhythm carry it.
struct DepthBadge<Content: View>: View {
    let key: String
    let label: String
    var depth: String? = nil
    @Binding var openKey: String?
    @ViewBuilder var content: () -> Content

    private var isOpen: Bool { openKey == key }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.select()
                withAnimation(.easeInOut(duration: 0.22)) { openKey = isOpen ? nil : key }
            } label: {
                HStack(spacing: 8) {
                    Text(label).font(.avenir(12, .medium)).foregroundStyle(Color.roomInk)
                    if let depth, !depth.isEmpty {
                        Text(depth).font(.avenir(11)).monospacedDigit()
                            .foregroundStyle(Color.roomInkFaint)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.roomInkFaint)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)   // HIG floor
                // `.interactive()`: measured — glass without it registers no press.
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

            if isOpen {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(.top, 12).padding(.horizontal, 2).padding(.bottom, 2)
            }
        }
    }
}

/// One glass section header used across the dock — a let-spaced ink-soft kicker
/// on the 8pt grid. The dock's rhythm depends on every section sharing this.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.avenir(10, .semibold))
            .kerning(1.4)
            .foregroundStyle(Color.roomInkFaint)
    }
}

extension OpenURLAction.Result {
    /// What every `Link` does: a web page opens over the app, never in Safari (L1).
    /// An address still opens in Maps and a number in Phone.
    static func overTheApp(_ url: URL) -> Self {
        ["http", "https"].contains(url.scheme) && url.host() != "maps.apple.com"
            ? .systemAction(prefersInApp: true) : .systemAction
    }
}
