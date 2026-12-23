import Foundation

/// Tools computed from the public index. Private fields must be authorized at
/// their source. A decision here only controls these two local calculations.
struct ArchiveResearch {
    enum Tool: String, CaseIterable {
        case coverage, placement
        func key(_ scope:String) -> String { "magazine.\(scope).\(rawValue).read" }
    }
    struct Membership: Decodable {
        let user_id, business_id, status:String
        let permissions:[String]?
        let start_date, end_date:String?
    }
    struct Brand: Decodable {
        let brand_name:String
        let brand_organization_id:String?
    }
    struct Publication: Decodable {
        let id:String
        let organization_id:String?
    }

    struct Summary: Equatable {
        var pages = 0, issues = 0, printed = 0
        var ad = 0, editorial = 0, unresolved = 0
    }

    static func summarize(_ pages:[MagazineService.Appearance],term:String,user:String,day:String,
                          roles:[Membership],brands:[Brand],publications:[Publication]) -> [Tool:Summary] {
        let name = MagazineService.normalized(term)
        guard !name.isEmpty else { return [:] }
        let active = roles.filter { role in
            role.user_id == user && role.status == "active" &&
            (role.start_date ?? day) <= day && (role.end_date ?? day) >= day
        }
        let houses = Set(brands.filter { MagazineService.normalized($0.brand_name) == name }
            .compactMap(\.brand_organization_id))
        // organization_brands.organization_id is a stockist or operator.
        // Its staff do not inherit the brand's authority.
        let house = houses.count == 1 ? houses.first : nil
        var reports:[Tool:Summary] = [:]
        for tool in Tool.allCases {
            func allowed(_ id:String?,_ scope:String) -> Bool {
                guard let id, !id.isEmpty else { return false }
                return active.contains {
                    $0.business_id == id && $0.permissions?.contains(tool.key(scope)) == true
                }
            }
            let wholeHouse = allowed(house,"brand")
            let files = Set(publications.filter { allowed($0.organization_id,"publisher") }.map(\.id))
            var tally = Summary()
            var issues = Set<String>()
            for page in pages {
                let hits = page.placements.filter {
                    $0.brand == name && (wholeHouse || files.contains($0.publicationID))
                }
                guard !hits.isEmpty else { continue }
                tally.pages += 1
                issues.insert(page.issue.storyCanon)
                // An interior page may have been collapsed from several
                // cover files. Count text only from an authorized copy.
                if wholeHouse ? page.inPrint : !page.printedFiles.isDisjoint(with:files) {
                    tally.printed += 1
                }
                let marks = Set(hits.map(\.ad))
                if marks == [true] { tally.ad += 1 }
                else if marks == [false] { tally.editorial += 1 }
                else { tally.unresolved += 1 }
            }
            tally.issues = issues.count
            if tally.pages > 0 { reports[tool] = tally }
        }
        return reports
    }
}
