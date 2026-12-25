// Inquiry.swift — one line to the house about a piece, a brand, an advertisement or
// a shop's product. ONE ask: identity is the device, so there is NO contact field —
// asking for email/phone was the lead-gen cruft the owner wanted gone. It goes through
// RequestStore like every request, so the answer shows in Requests.
// No price/availability invented, never a checkout.

import SwiftUI

struct InquiryForm: View {
    let subjectKind: String        // "piece" | "brand" | "ad" | "product" | "shop"
    let subject: String
    let slug: String
    let page: Int
    /// The exact item: product, shop, price and currency as shown, magazine piece.
    var context: [String: String] = [:]

    @State private var message = ""
    @State private var sending = false
    @State private var sent: UUID?
    @State private var store = RequestStore.shared

    private var line: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !sending && !line.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let asked = store.requests.first(where: { $0.id == sent }) {
                RequestSummary(request: asked).foregroundStyle(Color.roomInk)
            } else {
                Text(store.promise)
                    .font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)
                field(subjectKind == "product" ? "Size, colour, anything else" : "Your request", text: $message, axis: .vertical)
                // A quiet, right-set send — the house, not a lead-gen slab.
                HStack {
                    Spacer()
                    Button { send() } label: {
                        Group {
                            if sending { ProgressView().tint(Color.roomRed) }
                            else { Text(store.sendLabel).font(.avenir(14, .semibold)) }
                        }
                        .foregroundStyle(canSend ? Color.roomRed : Color.roomInkFaint)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .overlay(Capsule().stroke(canSend ? Color.roomRed.opacity(0.55) : Color.roomHairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain).disabled(!canSend)
                    .accessibilityIdentifier("inquiry.send")
                }
            }
        }
        .task { await store.askHouse() }
    }

    private func field(_ label: String, text: Binding<String>, axis: Axis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(label)
            TextField("", text: text, axis: axis)
                .font(.avenir(14)).foregroundStyle(Color.roomInk).tint(Color.roomRed)
                .lineLimit(axis == .vertical ? 6 : 1)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.roomHairline, lineWidth: 1))
                .accessibilityLabel(label)
        }
    }

    /// A shop's product as the guest sees it. What the shop doesn't give stays out.
    static func item(_ product: String?, shop: String, price: Double?, currency: String?) -> [String: String] {
        var item = ["unit": "org:\(shop)", "org_id": shop]
        item["product_id"] = product
        if let price, price > 0 {
            item["price"] = price == price.rounded() ? String(Int(price)) : String(price)
            item["currency"] = currency
        }
        return item
    }

    private func send() {
        guard canSend else { return }
        sending = true
        let note = String(line.prefix(600))
        var asked = ["slug": slug, "page": String(page), "unit": "\(subjectKind):\(subject)", "note": note]
        asked.merge(context) { _, exact in exact }
        let saving = store.saves
        Task {
            sent = await store.commit(kind: subjectKind, subject: subject, context: asked, message: note, saving: saving).id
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
                    .foregroundStyle(Color.lofficielGold)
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
