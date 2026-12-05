import SwiftUI
import CryptoKit
import ImageIO

/// The signed-off printable face is independent of the live digital vehicle.
enum CardPrintArtwork {
    enum ReadError: Error { case source, fingerprint, image }

    static func image(file: URL, expected: String) throws -> CGImage {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var checksum = SHA256()
        while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            checksum.update(data: chunk)
        }
        let actual = checksum.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw ReadError.fingerprint }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2200
              ] as CFDictionary) else { throw ReadError.image }
        return image
    }

    static func load(_ url: URL, digest: String) async throws -> CGImage {
        #if DEBUG
        if FixtureBackend.isActive, CardImprintFixtures.enabled, url == CardImprintFixtures.artworkURL {
            return try image(file: CardImprintFixtures.artFile, expected: digest)
        }
        #endif
        guard url.scheme == "https" else { throw ReadError.source }
        let (file, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme == "https" else { throw ReadError.source }
        return try image(file: file, expected: digest)
    }
}

struct CardPrintedFace: View {
    let url: URL
    let digest: String
    let issue: CardPrintCredit.Issue
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var message: String?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .accessibilityLabel(Text("Verified issued artwork"))
                    Text(issue.stamp).font(.headline)
                    Text("Issued \(issue.date) · Run \(issue.run)").font(.footnote)
                } else if let message {
                    Text(message)
                    Button("Try again") { attempt += 1 }
                } else { ProgressView("Checking the issued artwork…") }
            }
            .padding()
            .navigationTitle("Issued artwork").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: attempt) {
                message = nil
                do {
                    let face = try await CardPrintArtwork.load(url, digest: digest)
                    if !Task.isCancelled { image = face }
                } catch CardPrintArtwork.ReadError.fingerprint {
                    if !Task.isCancelled { message = "The image differs from the issuer’s archived fingerprint." }
                } catch {
                    if !Task.isCancelled { message = "The issued artwork could not be opened." }
                }
            }
        }
    }
}
