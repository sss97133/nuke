// Inquiry.swift — intent capture routed to a human. Used from the dock (piece /
// brand / ad) and the boutique (a product). ONE ask, zero forms: identity is the
// device (`MagazineService.clientId`), so there is NO contact field — asking for
// email/phone was the lead-gen cruft the owner wanted gone. POSTs /api/mag/inquire.
// No price/availability invented — a quiet request to a person, never a checkout.

import SwiftUI

struct InquiryForm: View {
    let subjectKind: String        // "piece" | "brand" | "ad" | "product"
    let subject: String
    let slug: String
    let page: Int

    @State private var message = ""
    @State private var sending = false
    @State private var sent = false
    @State private var sendFailed = false

    private var canSend: Bool { !sending && !message.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tell the house what you’re after — someone will reach out. No checkout, no obligation.")
                .font(.avenir(13)).foregroundStyle(Color.roomInkSoft).fixedSize(horizontal: false, vertical: true)

            if sent {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.roomRed)
                    Text("With the house — we’ll be in touch.").font(.avenir(14, .medium)).foregroundStyle(Color.roomInk)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                field("Your request", text: $message, axis: .vertical)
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
    private func send() {
        sending = true
        Task {
            do {
                try await MagazineService.inquire(subjectKind: subjectKind, subject: subject, slug: slug, page: page,
                                                  message: message)
                sent = true; sendFailed = false; Haptics.commit()
            } catch { sendFailed = true; Haptics.reject() }
            sending = false
        }
    }
}

// ─── The brand mark — favicon with a graceful text fallback (web EntityMark) ──

struct BrandMark: View {
    let brand: String
    var size: CGFloat = 22

    /// Guess the brand's domain: lowercased, spaces/punctuation stripped, .com.
    private var faviconURL: URL? {
        let host = brand.lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        guard !host.isEmpty else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host).com&sz=128")
    }

    var body: some View {
        CachedAsyncImage(url: faviconURL) { img in
            img.resizable().scaledToFit()
        } placeholder: {
            // Text-only fallback: the brand's initial in a hairline ring.
            Text(String(brand.prefix(1)).uppercased())
                .font(.didot(size * 0.6)).foregroundStyle(Color.roomInk)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
