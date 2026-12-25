// LegalLinks.swift — privacy, terms and support on nuke.ag.
//
// On the sign-in screen, the welcome screen and in Account. App Review looks for the privacy policy inside the
// app (Guideline 5.1.1(i)), and a person who can't sign in still needs a way to write to us.

import SwiftUI

struct LegalLinks: View {
    static let privacy = URL(string: "https://nuke.ag/privacy")!
    static let terms = URL(string: "https://nuke.ag/terms")!
    static let support = URL(string: "https://nuke.ag/support")!

    var body: some View {
        // Side by side while the words fit, one under the other at the largest text sizes.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NukeSpace.lg) { links }
            VStack(spacing: 0) { links }
        }
        .font(.footnote)
        .buttonStyle(.borderless)   // in a list row each link takes its own tap
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var links: some View {
        link("Privacy", Self.privacy)
        link("Terms", Self.terms)
        link("Support", Self.support)
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                .frame(minWidth: NukeSize.minTap, minHeight: NukeSize.minTap)
                .contentShape(Rectangle())
        }
    }
}
