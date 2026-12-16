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

struct CoverCaption: View {
    let issue: MagazineService.Issue
    var lead = false
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            if let p = issue.printed {
                Text(p.label.uppercased()).font(.caption2.weight(.semibold)).tracking(1.05)
                    .foregroundStyle(.secondary)
                Text(p.subject).font(.didot(lead ? 25:20,relativeTo:lead ? .title2:.headline))
            } else {
                Text(issue.title).font(.didot(lead ? 25:20,relativeTo:lead ? .title2:.headline))
            }
            if !lead || issue.printed?.variant != nil {
                Text([lead ? nil:issue.caption,issue.printed?.variant].compactMap{$0}.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal:false,vertical:true)
            .multilineTextAlignment(.leading).accessibilityElement(children:.combine)
    }
}
