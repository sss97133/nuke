// Inquiry.swift — intent capture routed to a human. Used from the dock (piece /
// brand / ad) and the boutique (a product). ONE ask, zero forms: identity is the
// device (`DeviceID`), so there is NO contact field — asking for
// email/phone was the lead-gen cruft the owner wanted gone. Uses RequestStore.
// No price/availability invented — a quiet request to a person, never a checkout.

import SwiftUI

struct InquiryForm: View {
    let subjectKind: String        // "piece" | "brand" | "ad" | "product"
    let subject: String
    let slug: String
    let page: Int
    var productID: String? = nil
    var priceText: String? = nil

    @State private var message = ""
    @State private var sending = false
    @State private var sent = false
    @State private var sendFailed = false

    private var canSend: Bool { !sending && (subjectKind == "product" || !message.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tell the house what you’re after — someone will reach out. No checkout, no obligation.")
                .font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)

            if sent {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.roomRed)
                    Text("With the house — follow it in Requests.").font(.avenir(14, .medium)).foregroundStyle(Color.roomInk)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                field(subjectKind == "product" ? "Size, colour, anything else" : "Your request", text: $message, axis: .vertical)
                // The app's one revenue action must never fail silently
                // (audit major #1: the catch was only a haptic).
                if sendFailed {
                    Text("The house didn't receive it — try again.")
                        .font(.avenir(12)).foregroundStyle(Color.roomRed)
                }
                // A quiet, right-set send — the house, not a lead-gen slab.
                HStack {
                    Spacer()
                    Button { send() } label: {
                        Group {
                            if sending { ProgressView().tint(Color.roomRed) }
                            else { Text("Send to the house").font(.avenir(14, .semibold)) }
                        }
                        .foregroundStyle(canSend ? Color.roomRed : Color.roomInkFaint)
                        .padding(.vertical, 9).padding(.horizontal, 18)
                        .overlay(Capsule().stroke(canSend ? Color.roomRed.opacity(0.55) : Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain).disabled(!canSend)
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, axis: Axis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(label)
            TextField("", text: text, axis: axis)
                .font(.avenir(14)).foregroundStyle(Color.roomInk).tint(Color.roomRed)
                .lineLimit(axis == .vertical ? 6 : 1)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.roomHairline, lineWidth: 1))
        }
    }
    /// A piece can be asked for without a word: the request says which one, and the price that was shown.
    private var words: String {
        let line = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard subjectKind == "product" else { return line }
        return ["I would like " + subject + (priceText.map { ", " + $0 } ?? ""), line].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    private func send() {
        sending = true
        Task {
            do {
                // Same instant-commit path as the island: remembered on the phone
                // first, so it shows in the Requests tray with its status (nav
                // audit trap M2: inquiries used to vanish after "sent").
                let r = await RequestStore.shared.commit(
                    kind: subjectKind, subject: subject,
                    context: IslandRequest.inquiryContext(kind: subjectKind, subject: subject,
                                                          slug: slug, page: page, productID: productID),
                    message: words)
                if r.status == "unsent" { throw URLError(.cannotConnectToHost) }
                sent = true; sendFailed = false
            } catch { sendFailed = true }
            sending = false
        }
    }
}

// ─── The brand mark — favicon with a graceful text fallback (web EntityMark) ──

struct BrandMark: View {
    let brand: String
    /// The org's OWN mirrored mark, when one has been captured. Always outranks a guess.
    var logo: String? = nil
    /// Non-nil marks this as an ORGANIZATION (a real subject on the island) rather than a
    /// magazine brand. Orgs never fall through to a guessed domain — see below.
    var category: String? = nil
    var size: CGFloat = 22

    /// Guess the brand's domain: lowercased, spaces/punctuation stripped, .com.
    ///
    /// ONLY legitimate for magazine brands (Dior -> dior.com), where the maison and the
    /// domain genuinely correspond. It is NOT legitimate for island organizations: it
    /// invented `villaahava.com` for Villa Ahava, and because Google's favicon service
    /// answers 200 with its OWN placeholder for domains that do not resolve, that
    /// placeholder rendered AS the villa's brand mark on a tier-1 profile. A guessed fact
    /// dressed as an observed one is exactly what this product exists to prevent.
    private var faviconURL: URL? {
        let host = brand.lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        guard !host.isEmpty else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host).com&sz=128")
    }

    /// The brand's initial in Didot — the honest fallback. Says "no mark captured"
    /// without pretending otherwise.
    private var initial: some View {
        Text(String(brand.prefix(1)).uppercased())
            .font(.didot(size * 0.6)).foregroundStyle(Color.roomInk)
    }

    var body: some View {
        Group {
            if category == "villa" {
                // Villas are multi-managed properties, not brands. The mark on a villa is
                // its agency's, which is why 244 of them wore one identical binary. The
                // house glyph is the whole class's mark — same rule the map already applies
                // in pinDot(); this is that rule ported, not a new one.
                Image(systemName: "house.fill")
                    .font(.system(size: size * 0.52, weight: .medium))
                    .foregroundStyle(Color.lofficielRed)
            } else if let logo, let url = URL(string: logo) {
                CachedAsyncImage(url: url) { img in
                    img.resizable().scaledToFit()
                } placeholder: { initial }
            } else if category != nil {
                // A known org with no captured mark. Absence is rendered AS absence —
                // never backfilled with a stranger's favicon.
                initial
            } else {
                // Magazine brand: the domain guess is defensible here.
                CachedAsyncImage(url: faviconURL) { img in
                    img.resizable().scaledToFit()
                } placeholder: { initial }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
