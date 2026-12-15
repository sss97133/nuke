// PhotoCopy.swift: the small JPEG stored beside an original.
//
// Originals are HEIC, which no model accepts, and a server-side render is billed per photo. So the phone,
// which already holds the original, stores a 1080 px JPEG next to it, and a person's own agent is handed
// that file. Size chosen 2026-12-15 on 20 photos: 400 px names the scene, 1080 px is the smallest that
// still read a useful share of the text (49 strings against 70 at 2048 px), at about 209 KB a photo.
//
// The copy is owed only after the original's row is in, and it is made from the file the original was
// staged in. It never delays, fails or counts against a photo. No row and no column names it: its path
// follows from the person and the original's hash, and the stored object is the record that it exists.

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PhotoCopy {
    static let maxPixel = 1080
    static let quality = 0.7
    /// Uploads never overwrite, so a different size or quality needs a different name here and in
    /// supabase/functions/mcp-connector/ownPhotos.ts.
    static let fileName = "nuke-copy-1080-q70.jpg"

    static func path(userId: String, sha256: String) -> String {
        Config.storagePath(userId: userId, sha256: sha256, filename: fileName)
    }

    /// Upright pixels and nothing else: the copy may go to a model, so the original's place, time and
    /// camera tags are not carried over.
    static func jpeg(from file: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

/// One copy owed. `source` is the staged original until the JPEG is written, then `file` is the JPEG.
struct PhotoCopyItem: Codable, Equatable, Sendable {
    let userID: String
    let sha256: String
    var source: String?
    var file: String?
    var transferID: String?
    var attempts = 0

    var path: String { PhotoCopy.path(userId: userID, sha256: sha256) }
    var files: [String] { [source, file].compactMap { $0 } }
}

/// Kept in its own file, so a queue written by an older build still opens. Pure, so a test can drive it.
struct PhotoCopyQueue: Codable, Equatable, Sendable {
    static let taskPrefix = "copy:"
    static let maxAttempts = 5
    var items: [PhotoCopyItem] = []

    /// False when this person's copy of these bytes is already owed.
    @discardableResult
    mutating func owe(userID: String, sha256: String, source: String) -> Bool {
        guard !items.contains(where: { $0.userID == userID && $0.sha256 == sha256 }) else { return false }
        items.append(PhotoCopyItem(userID: userID, sha256: sha256, source: source))
        return true
    }

    func nextToMake(userID: String) -> PhotoCopyItem? { items.first { $0.userID == userID && $0.source != nil } }
    func ready(userID: String) -> [PhotoCopyItem] {
        items.filter { $0.userID == userID && $0.file != nil && $0.transferID == nil }
    }
    func transfer(_ id: String) -> PhotoCopyItem? { items.first { $0.transferID == id } }

    mutating func made(_ item: PhotoCopyItem, file: String) {
        guard let i = items.firstIndex(of: item) else { return }
        items[i].source = nil
        items[i].file = file
    }

    mutating func started(_ item: PhotoCopyItem, transferID: String) {
        guard let i = items.firstIndex(of: item) else { return }
        items[i].transferID = transferID
    }

    mutating func remove(_ item: PhotoCopyItem) { items.removeAll { $0 == item } }

    /// A failed transfer goes again on a later wake. Only the server's answer counts as an attempt; a
    /// lost connection does not. Returns true when the copy was given up, which leaves the photo as it is.
    @discardableResult
    mutating func failed(_ item: PhotoCopyItem, counts: Bool) -> Bool {
        guard let i = items.firstIndex(of: item) else { return false }
        items[i].transferID = nil
        if counts { items[i].attempts += 1 }
        guard items[i].attempts >= Self.maxAttempts else { return false }
        items.remove(at: i)
        return true
    }

    /// A transfer the session no longer knows ended with the app.
    mutating func requeueOrphans(live: Set<String>) {
        for i in items.indices { if let id = items[i].transferID, !live.contains(id) { items[i].transferID = nil } }
    }
}
