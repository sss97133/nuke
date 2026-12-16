import SwiftUI

// Labels describe this particular photograph or art cover. Issue identifiers,
// canonical story keys and person lookups must stay independent of these lines.
struct PrintedCover: Decodable {
    let label, subject: String
    let photographer, variant: String?
    static let shelf: [String:PrintedCover] = {
        guard let url = Bundle.main.url(forResource:"CoverCredits",withExtension:"json"),
              let data = try? Data(contentsOf:url) else { return [:] }
        return (try? JSONDecoder().decode([String:PrintedCover].self,from:data)) ?? [:]
    }()
}

extension MagazineService.Issue {
    var printed: PrintedCover? { PrintedCover.shelf[slug] }
    var displayCredit: String {
        guard let p = printed else { return title }
        return [p.label,p.subject,p.variant].compactMap{$0}.joined(separator:" · ")
    }
    var searchCredit: String {
        [displayCredit, printed?.photographer, title, caption, brandName]
            .compactMap{$0}.joined(separator:" ")
    }
}

/// Use the actual trim of the loaded issue. An approximate size only belongs
/// to the loading state. In particular the first printed scans vary in width.
struct PrintedCoverImage: View {
    let issue: MagazineService.Issue
    var thumbnail = true
    var body: some View {
        CachedAsyncImage(url:thumbnail ? MagazineService.pageRenderURL(slug:issue.slug,page:1,width:420) : issue.coverURL) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Color.roomInk.opacity(0.06)
                .aspectRatio(issue.publisher == "lofficiel_stbarth" ? 0.77 : 0.707,contentMode:.fit)
                .overlay { Image(systemName:"book").foregroundStyle(.secondary) }
        }
        .frame(maxWidth:.infinity,alignment:.topLeading)
    }
}

struct CoverCaption: View {
    let issue: MagazineService.Issue
    var lead = false
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            if let p = issue.printed {
                Text(p.label.uppercased()).font(.caption2.weight(.semibold)).tracking(1.05)
                    .lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.76)
                    .foregroundStyle(.secondary)
            }
            Text(issue.printed?.subject ?? issue.title)
                .font(.didot(lead ? 25:20,relativeTo:lead ? .title2:.headline))
                .fixedSize(horizontal:false,vertical:true)
                .layoutPriority(1)
            if !lead || issue.printed?.variant != nil {
                Text([lead ? nil:issue.caption,issue.printed?.variant].compactMap{$0}.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    .frame(maxHeight:lead ? nil:.infinity,alignment:.bottomLeading)
            }
        }
            .multilineTextAlignment(.leading).accessibilityElement(children:.combine)
    }
}
