// cut.swift — the car's cut-out from the Mac's own Vision, for a simulator that cannot make one.
//   swiftc cut.swift -o cut && ./cut <answer of vehicle_card_layers> <folder>      writes car-<n>-cut.png, grey, as large as the photo

import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision

struct Row: Decodable {
    struct Card: Decodable { let layers: [Layer], finishes: [String: Finish] }
    struct Layer: Decodable { let finish: String, file: String? }
    struct Finish: Decodable { let fill: String }
    let card: Card
}

/// The number of the thing that covers most of the picture.
func largest(_ labels: CVPixelBuffer) -> Int? {
    CVPixelBufferLockBaseAddress(labels, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(labels)?.assumingMemoryBound(to: UInt8.self) else { return nil }
    var points = [Int](repeating: 0, count: 256)
    for y in 0 ..< CVPixelBufferGetHeight(labels) {
        for x in 0 ..< CVPixelBufferGetWidth(labels) { points[Int(base[y * CVPixelBufferGetBytesPerRow(labels) + x])] += 1 }
    }
    points[0] = 0
    return points.indices.max { points[$0] < points[$1] }
}

func cut(_ address: String, to file: URL) throws -> String {
    guard let url = URL(string: address) else { return "no address" }
    let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1440] as CFDictionary
    guard let source = CGImageSourceCreateWithData(try Data(contentsOf: url) as CFData, nil), let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, small) else { return "no photo" }
    let on = VNImageRequestHandler(cgImage: photo, options: [:]), ask = VNGenerateForegroundInstanceMaskRequest()
    try on.perform([ask])
    guard let found = ask.results?.first, let car = largest(found.instanceMask) else { return "nothing stands out" }
    let mask = try found.generateScaledMaskForImage(forInstances: IndexSet(integer: car), from: on)
    CVPixelBufferLockBaseAddress(mask, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask) / 4
    guard let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: Float.self) else { return "no mask" }
    var grey = [UInt8](repeating: 0, count: w * h)
    for y in 0 ..< h { for x in 0 ..< w { grey[y * w + x] = UInt8(max(0, min(1, base[y * row + x])) * 255) } }
    let picture = grey.withUnsafeMutableBytes { p in
        CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
    }
    guard let picture, let out = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { return "not written" }
    CGImageDestinationAddImage(out, picture, nil)
    return CGImageDestinationFinalize(out) ? "\(w) x \(h) of a photo \(photo.width) x \(photo.height)" : "not written"
}

let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
for (n, row) in rows.enumerated() {
    guard let address = row.card.layers.first(where: { row.card.finishes[$0.finish]?.fill == "photo" })?.file else { continue }
    let file = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("car-\(n)-cut.png")
    do {
        let said = try cut(address, to: file)
        print("BENCH the Mac cuts out car \(n): \(said)")
    } catch { print("BENCH the Mac cannot cut out car \(n): \(error)") }
}
