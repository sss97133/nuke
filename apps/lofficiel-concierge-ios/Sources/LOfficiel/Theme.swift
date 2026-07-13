// Theme.swift — the L'Officiel editorial visual language, ported from the web
// tokens (src/app/globals.css): a light paper base, near-black ink, the house
// red as the SOLE accent, Didot HTF for display and Avenir Next for body —
// rendered over iOS 26 Liquid Glass. Vogue-app editorial meets Apple materials.

import SwiftUI
import UIKit
import CoreText

// ─── Palette (web parity: --background/--foreground/--accent) ────────────────

extension Color {
    /// Near-white editorial paper (#FAFAF8) — the reading base.
    static let lofficielPaper = Color(red: 0.980, green: 0.980, blue: 0.972)
    /// Near-black ink (#131312) — text and rules.
    static let lofficielInk = Color(red: 0.075, green: 0.075, blue: 0.071)
    /// The house red (#DE0017) — the one accent, used sparingly.
    static let lofficielRed = Color(red: 0.871, green: 0.000, blue: 0.090)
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
    var color: Color = .lofficielInk
    init(_ text: String, size: CGFloat = 28, color: Color = .lofficielInk) {
        self.text = text; self.size = size; self.color = color
    }
    var body: some View {
        Text(text).font(.didot(size)).foregroundStyle(color)
    }
}

/// A let-spaced sans eyebrow in the house red — section kickers.
struct Eyebrow: View {
    let text: String
    var color: Color = .lofficielRed
    init(_ text: String, color: Color = .lofficielRed) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .font(.avenir(10, .semibold))
            .kerning(1.6)
            .foregroundStyle(color)
    }
}
