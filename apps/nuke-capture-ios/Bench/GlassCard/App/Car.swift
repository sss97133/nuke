import CoreGraphics
import ImageIO
import SwiftUI

/// ROWS=<file> CAR=<n>: the nth card of an answer of vehicle_card_layers, made the way the app makes it, on the listing's own photo.
/// CUT=<file> is the car's cut-out as a grey picture, for a simulator that cannot cut one out itself.
enum Car {
    private struct Row: Decodable { let card: GlassCardRows }

    static func face() async -> GlassCardFace? {
        do {
            let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(filePath: Env.s("ROWS", "")))), n = Int(Env.s("CAR", "0")) ?? 0
            guard rows.indices.contains(n), let address = rows[n].card.photoURL, let url = URL(string: address) else { return nil }
            let card = rows[n].card, (data, _) = try await URLSession.shared.data(from: url)
            let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1440] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, small) else { return nil }
            let a = CACurrentMediaTime(), own = GlassCardCut(photo), b = CACurrentMediaTime(), cut = own ?? given()
            print("BENCH photo \(photo.width) x \(photo.height), cut out \(own != nil ? "here" : cut != nil ? "on the Mac" : "nowhere") in \(Int((b - a) * 1000)) ms, box \(cut?.box ?? .zero)")
            let face = await GlassCardPress.shared.face(card, photo: photo, address: address, cut: cut)
            print("BENCH made in \(Int((CACurrentMediaTime() - b) * 1000)) ms")
            print("SAYS|\(face?.title ?? "nothing")")
            if let face, Env.s("NUMBERS", "") == "1" { numbers(face) }
            return face
        } catch {
            print("BENCH no card: \(error)")
            return nil
        }
    }

    private static func given() -> GlassCardCut? {
        guard let source = CGImageSourceCreateWithURL(URL(filePath: Env.s("CUT", "/none")) as CFURL, nil), let grey = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let w = grey.width, h = grey.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(grey, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var mask = [Float](repeating: 0, count: (w + 2) * (h + 2))
        for y in 0 ..< h { for x in 0 ..< w { mask[(y + 1) * (w + 2) + x + 1] = Float(bytes[y * w + x]) / 255 } }
        return GlassCardCut(mask: mask, w + 2, h + 2, step: 1)
    }

    /// Every part's place and numbers, to set beside those of another renderer.
    private static func numbers(_ face: GlassCardFace) {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", v) }
        func box(_ b: CGRect) -> String { [b.minX, b.minY, b.maxX, b.maxY].map(n).joined(separator: " ") }
        for r in face.regions {
            let at = (r.fillAt + r.ridgeAt + r.formAt + r.bevel).map { String(format: "%.4f", $0) }.joined(separator: " ")
            print("PART|\(r.key)|\(r.level)|\(r.kind) \(r.fill) \(r.ridge) \(r.form)|\(box(r.outline.cgPath.boundingBoxOfPath))|\(at)|\(r.clear) \(r.milk) \(r.seam ?? -1) \(r.height ?? -1)")
        }
        for t in face.letters {
            let b = t.outlines.dropFirst().reduce(t.outlines[0].cgPath.boundingBoxOfPath) { $0.union($1.cgPath.boundingBoxOfPath) }
            print("WORD|\(t.piece)|\(box(b))|\(n(t.edgeWidth))")
        }
    }
}
