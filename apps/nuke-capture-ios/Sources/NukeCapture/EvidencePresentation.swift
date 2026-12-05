// Shared hierarchy for native sheets that explain a claim or a card value.
import SwiftUI

struct EvidenceSheetHeader: View {
    let eyebrow: String
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(title).font(.title2.weight(.semibold)).textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum EvidenceWords {
    /// Use supplied names and known platforms first. An internal identifier can still be
    /// inspected in the evidence details, but is never the name of a publication.
    static func source(label: String?, slug: String? = nil, kind: String? = nil, url: URL? = nil) -> String {
        for candidate in [label, slug].compactMap({ NukeDisplay.text($0) }) {
            switch candidate.lowercased() {
            case "ai visual", "ai_visual": return "Automated photo reading"
            case "user-submission listing", "user-submission_listing": return "User-submitted listing"
            case "vehicles", "vehicle record": return "Vehicle record"
            case "vehicle_images": continue
            default: break
            }
            let known = CapturedListings.sourceName(candidate.lowercased())
            if known != candidate.lowercased() { return known }
        }
        if let label = NukeDisplay.text(label), !label.contains("_"), !label.hasPrefix("public."),
           !label.contains("→"), UUID(uuidString: label) == nil { return label }
        if let host = ExploreCardDrill.host(url) { return host }
        switch kind {
        case "image", "photo", "image_reading": return "Photo evidence"
        case "document": return "Document"
        case "owner": return "Owner"
        case "registry", "reference": return "Reference"
        case "listing": return "Listing"
        case "observation": return "Recorded observation"
        case "agent": return "Automated reading"
        case "model": return "Model estimate"
        case "legacy": return "Vehicle record"
        default: return "Recorded source"
        }
    }
}
