// Inquiry.swift — intent capture routed to a human. Used from the dock (piece /
// brand / ad) and the boutique (a product). One text field for the ask, one for
// contact; POSTs /api/mag/inquire. No price/availability invented — a request
// for a person, never a checkout.

import SwiftUI

struct InquiryForm: View {
    let subjectKind: String        // "piece" | "brand" | "ad" | "product"
    let subject: String
    let slug: String
    let page: Int

    @State private var message = ""
    @State private var contact = ""
    @State private var sending = false
    @State private var sent = false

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
                field("Email or phone", text: $contact, axis: .horizontal)
                Button { send() } label: {
                    Group { if sending { ProgressView().tint(Color.roomBackground) } else { Text("Send to the concierge") } }
                        .font(.avenir(15, .semibold)).foregroundStyle(Color.roomBackground)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.roomRed, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).disabled(sending || contact.trimmingCharacters(in: .whitespaces).isEmpty)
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
                                                  message: message, contact: contact)
                sent = true; Haptics.commit()
            } catch { Haptics.reject() }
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
