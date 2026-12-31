// SubjectLift.swift — the hero interaction: Apple Vision subject-lift on a
// magazine page, the iOS-Photos feel. A firm tap on a subject lassos it
// (VNGenerateForegroundInstanceMaskRequest for the pixel cutout + human
// rectangles for crisp tap targets), locks with a haptic, dims the rest of the
// page, and reveals that subject's data inline — from which it can be ordered
// straight through the concierge.
//
// Vision derives a foreground mask and human rectangles on device. The
// wardrobe can also use the published subject boxes before Vision is ready.

import SwiftUI
import UIKit
import Vision
import CoreImage
import CoreVideo

// ─── The engine ──────────────────────────────────────────────────────────────

@MainActor
final class SubjectLiftEngine: ObservableObject {
    /// One lifted subject: a normalized frame (top-left origin, 0…1 in page
    /// space) plus the transparent cutout of the whole foreground for the glow.
    struct Subject: Identifiable, Equatable {
        let id: Int
        let frame: CGRect          // normalized, top-left origin
        static func == (a: Subject, b: Subject) -> Bool { a.id == b.id }
    }

    struct Analysis {
        var subjects: [Subject] = []
        var cutout: UIImage?       // whole-foreground, background transparent
    }

    // A reference can change books without closing the reader. Use the same
    // canonical image URL for the image, in-flight work, hit tests and cutout.
    @Published private var byPage: [URL: Analysis] = [:]
    private var analyzing: Set<URL> = []
    private var recent: [URL] = []

    func analysis(for page: URL) -> Analysis? { byPage[page] }

    /// Analyze a page's image once; cache the result. Safe to call repeatedly.
    func analyze(page: URL, image: UIImage) {
        guard byPage[page] == nil, !analyzing.contains(page), let cg = image.cgImage else { return }
        analyzing.insert(page)
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.run(cg: cg)
            await self?.record(result,for:page)
        }
    }

    private func record(_ result:Analysis,for page:URL) {
        analyzing.remove(page)
        // Keep neighbouring spreads without retaining a whole book of masks.
        recent.append(page)
        if recent.count > 6 { byPage.removeValue(forKey:recent.removeFirst()) }
        byPage[page] = result
    }

    /// Which subject sits under a normalized tap point (smallest containing box).
    func subject(for page: URL, at p: CGPoint) -> Subject? {
        (byPage[page]?.subjects ?? [])
            .filter { $0.frame.contains(p) }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    // ─── Vision (off the main actor) ─────────────────────────────────────────

    private nonisolated static func run(cg: CGImage) -> Analysis {
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        var out = Analysis()

        // Crisp tap targets: humans on the page (fashion editorial = people).
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        try? handler.perform([humans])
        var boxes: [CGRect] = []
        for obs in (humans.results ?? []) {
            boxes.append(visionToTopLeft(obs.boundingBox))
        }

        // The lift cutout + a fallback subject box when no humans were found.
        let maskReq = VNGenerateForegroundInstanceMaskRequest()
        if (try? handler.perform([maskReq])) != nil,
           let mask = maskReq.results?.first {
            if let buf = try? mask.generateMaskedImage(
                ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: false) {
                out.cutout = imageFromBuffer(buf)
            }
            if boxes.isEmpty, let box = try? mask.generateScaledMaskForImage(
                forInstances: mask.allInstances, from: handler),
               let r = boundingBox(ofMask: box) {
                boxes.append(r)
            }
        }

        out.subjects = boxes.enumerated().map { Subject(id: $0.offset, frame: $0.element) }
        return out
    }

    /// Vision's bottom-left normalized box → SwiftUI top-left normalized frame.
    private nonisolated static func visionToTopLeft(_ b: CGRect) -> CGRect {
        CGRect(x: b.minX, y: 1 - b.minY - b.height, width: b.width, height: b.height)
    }

    private nonisolated static func imageFromBuffer(_ buf: CVPixelBuffer) -> UIImage? {
        let ci = CIImage(cvPixelBuffer: buf)
        let ctx = CIContext(options: nil)
        guard let cg = ctx.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Normalized top-left bounding box of the non-zero region of a mask buffer.
    private nonisolated static func boundingBox(ofMask buf: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
        guard w > 0, h > 0, let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buf)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        // Coarse scan — one sample every few px is plenty for a box.
        let step = max(1, min(w, h) / 120)
        var minX = w, minY = h, maxX = 0, maxY = 0, found = false
        var y = 0
        while y < h {
            let row = ptr + y * stride
            var x = 0
            while x < w {
                if row[x] > 40 {
                    if x < minX { minX = x }; if x > maxX { maxX = x }
                    if y < minY { minY = y }; if y > maxY { maxY = y }
                    found = true
                }
                x += step
            }
            y += step
        }
        guard found, maxX > minX, maxY > minY else { return nil }
        return CGRect(x: CGFloat(minX) / CGFloat(w), y: CGFloat(minY) / CGFloat(h),
                      width: CGFloat(maxX - minX) / CGFloat(w), height: CGFloat(maxY - minY) / CGFloat(h))
    }
}

// ─── The lift overlay: dim the page, glow the subject, draw the lasso ────────

struct SubjectLiftOverlay: View {
    let analysis: SubjectLiftEngine.Analysis?
    let lifted: SubjectLiftEngine.Subject?
    /// The rect the page image actually occupies (letterbox-corrected).
    let pageRect: CGRect

    var body: some View {
        ZStack {
            if let lifted {
                // Dim everything, then punch the subject back to full clarity —
                // the Photos subject-lift read.
                let f = denormalize(lifted.frame)
                // Keep the selected person visible while the mask loads,
                // or when only a stored rectangle was available.
                Path { path in
                    path.addRect(pageRect)
                    path.addRoundedRect(in:f,cornerSize:CGSize(width:14,height:14))
                }.fill(.black.opacity(0.40),style:FillStyle(eoFill:true))
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.lofficielRed, lineWidth: 2.5)
                    .frame(width: f.width, height: f.height)
                    .position(x: f.midX, y: f.midY)
                    .shadow(color: Color.lofficielRed.opacity(0.5), radius: 8)
                    .allowsHitTesting(false)
            }
        }
        // The lit subject cutout, drawn over the dim so it "pops" off the page.
        .overlay {
            if let lifted, let cutout = analysis?.cutout {
                let frame = denormalize(lifted.frame)
                Image(uiImage: cutout)
                    .resizable()
                    .scaledToFit()
                    .frame(width: pageRect.width, height: pageRect.height)
                    .position(x: pageRect.midX, y: pageRect.midY)
                    .mask { Rectangle().frame(width:frame.width,height:frame.height).position(x:frame.midX,y:frame.midY) }
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: lifted)
    }

    private func denormalize(_ n: CGRect) -> CGRect {
        CGRect(x: pageRect.minX + n.minX * pageRect.width,
               y: pageRect.minY + n.minY * pageRect.height,
               width: n.width * pageRect.width,
               height: n.height * pageRect.height)
    }
}
