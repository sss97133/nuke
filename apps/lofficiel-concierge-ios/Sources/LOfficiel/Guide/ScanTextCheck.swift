import SwiftUI
import Vision

/// An optional second look at the public scan, on the reader's device.
/// Machine text stays here. Only reviewed transcriptions enter attribution.
struct ScanTextCheck: View {
    let url: URL
    let term: String
    @State private var attempt = 0
    @State private var excerpts: [String]?
    @State private var failed = false

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Divider()
            if let excerpts {
                Eyebrow("Automatic reading · Check against the scan")
                if excerpts.isEmpty {
                    Text("No legible match found. Open the page to inspect it.").font(.subheadline)
                }
                ForEach(excerpts,id:\.self) { words in
                    Text(words).textSelection(.enabled).accessibilityIdentifier("scan.text")
                }
                Text("Automatic readings are excluded from research totals.").font(.footnote).foregroundStyle(.secondary)
            } else if attempt == 0 || failed {
                Button(failed ? "Try reading the scan again" : "Read text from scan") {
                    failed = false
                    attempt += 1
                }.accessibilityIdentifier("scan.check")
            } else {
                ProgressView("Reading the page…")
            }
        }
        .task(id:attempt) {
            guard attempt > 0 else { return }
            do {
                let lines = try await Self.read(url,term:term)
                try Task.checkCancellation()
                excerpts = lines
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    nonisolated private static func read(_ url:URL,term:String) async throws -> [String] {
        let (data,response) = try await URLSession.shared.data(from:url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return try scanExcerpts(data,term:term)
    }

    nonisolated static func scanExcerpts(_ data:Data,term:String) throws -> [String] {
        let matches = try recognize(data, term: term, footer: false)
        guard matches.isEmpty else { return matches }
        try Task.checkCancellation()
        // Small type in the lower margin may disappear in a whole-page reading.
        // Re-read that region on the device, keeping the same name matcher.
        return try recognize(data, term: term, footer: true)
    }

    nonisolated private static func recognize(_ data: Data, term: String, footer: Bool) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR","en-US"]
        request.usesLanguageCorrection = false
        if footer {
            request.minimumTextHeight = 0.003
            request.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: 0.21)
        }
        try VNImageRequestHandler(data:data,options:[:]).perform([request])
        let name = MagazineService.PrintName(term)
        var snippets:[String] = []
        let lines = request.results ?? []
        for (i,line) in lines.enumerated() {
            try Task.checkCancellation()
            guard let words = line.topCandidates(1).first?.string, !name.readings(words).isEmpty else { continue }
            var value = words
            // A maker on its own line often follows a short product label.
            // Only take a vertically adjacent line from the same column.
            if i > 0, name.forms.contains(MagazineService.normalized(words)) {
                let prior = lines[i-1]
                let a = prior.boundingBox, b = line.boundingBox
                let gap = a.minY - b.maxY
                if a.midY > b.midY, gap < max(a.height,b.height),
                   abs(a.midX-b.midX) < min(a.width,b.width)/2,
                   let label = prior.topCandidates(1).first?.string {
                    value = label + " " + words
                }
            }
            if !snippets.contains(value) { snippets.append(value) }
        }
        return snippets
    }
}
