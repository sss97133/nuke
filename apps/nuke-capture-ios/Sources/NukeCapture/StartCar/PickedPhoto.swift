// PickedPhoto.swift: one photo the person chose, made ready to send. The place it was taken is removed from the file and
// is not put on the row: stored photos have public addresses, and a car is usually photographed at home.

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PickedPhoto {
    struct Ready: Equatable, Sendable {
        let data: Data
        let filename: String
        let takenAt: Date?
        let cameraMake: String?
        let cameraModel: String?
    }

    enum Failure: Error { case unreadable }

    /// A JPEG of the same picture with its time, camera and orientation, and no place.
    nonisolated static func ready(_ original: Data) throws -> Ready {
        let out = NSMutableData()
        guard let source = CGImageSourceCreateWithData(original as CFData, nil), CGImageSourceGetCount(source) > 0,
              let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.unreadable }
        CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyGPSDictionary: kCFNull as Any,
            kCGImagePropertyIPTCDictionary: kCFNull as Any,
            kCGImageMetadataShouldExcludeGPS: true,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
        let data = out as Data
        guard !hasPlace(data) else { throw Failure.unreadable }
        let camera = CameraEXIF.cameraInfo(from: original)
        return Ready(data: data, filename: "\(SupabaseService.sha256Hex(data).prefix(16)).jpg",
                     takenAt: CameraEXIF.captureDate(from: original), cameraMake: camera.0, cameraModel: camera.1)
    }

    nonisolated static func hasPlace(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return all[kCGImagePropertyGPSDictionary] != nil
    }
}
