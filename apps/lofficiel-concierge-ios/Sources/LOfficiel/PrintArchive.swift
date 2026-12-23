import Foundation

extension MagazineService {
    /// Search the two published libraries. Keep the actual edition file on
    /// every hit. A grouped brand footprint can attribute one variant's
    /// cover to the first file in an issue.
    struct Placement: Hashable {
        let publicationID: String
        let brand: String
        let ad: Bool?
    }

    struct Appearance: Identifiable {
        let issue: Issue
        let page: Int
        let inPrint: Bool
        var indexed: Bool
        let caption: String?
        var placements: Set<Placement> = []
        var printedFiles: Set<String> = []
        var id: String { "\(issue.slug).\(page)" }
        var source: String {
            if inPrint { return "In print" }
            return caption == nil ? "Index only" : "Credit"
        }
    }

    struct Archive {
        var pages: [Appearance] = []
        var incomplete = false
        var savedOn:String?
        var issueCount: Int { Set(pages.map(\.issue.storyCanon)).count }
    }

    /// PostgREST imatch accepts a regular expression. Build it only from
    /// letters and digits, never from a reader's punctuation or operators.
    static func printPattern(_ term: String) -> String? {
        let plain = term.folding(options: [.diacriticInsensitive,.caseInsensitive], locale: Locale(identifier:"fr"))
        let words = plain.split { !$0.isLetter && !$0.isNumber }
        guard words.joined().count >= 2, plain.count <= 80 else { return nil }
        let letters: [Character:String] = [
            "a":"[aàáâäãå]","c":"[cç]","e":"[eèéêë]","i":"[iìíîï]",
            "n":"[nñ]","o":"[oòóôöõø]","u":"[uùúûü]","y":"[yÿý]"
        ]
        let pattern = words.map { word in word.map { letters[$0] ?? String($0) }.joined() }
            .joined(separator:"[^[:alnum:]]{1,}")
        return "\\m" + pattern + "\\M"
    }

    static func archive(_ term: String, shelf: [Issue]) async throws -> Archive {
        guard let pattern = printPattern(term) else { return Archive() }
        let books = shelf.filter { ownedPublishers.contains($0.publisher) && $0.pageCount > 0 }
        guard !books.isEmpty else { throw URLError(.resourceUnavailable) }
        let ids = "in.(\(books.map(\.id).joined(separator:",")))"
        let slugs = "in.(\(books.map(\.slug).joined(separator:",")))"
        let match = "imatch." + pattern
        // Cap very broad requests, explicitly reporting a partial result.
        let limit = URLQueryItem(name:"limit", value:"500")
        async let text = try? restGET("publication_pages", timeout:8, query:[
            .init(name:"select", value:"publication_id,page_number"),
            .init(name:"publication_id", value:ids), .init(name:"extracted_text", value:match),
            .init(name:"order", value:"publication_id,page_number"), limit])
        async let tags = try? restGET("mag_brand_page_facts", timeout:8, query:[
            .init(name:"select", value:"slug,page_number,brand,is_ad"),
            .init(name:"slug", value:slugs), .init(name:"brand", value:match),
            .init(name:"order", value:"slug,page_number,brand"), limit])
        async let pieces = try? restGET("garments", timeout:8, query:[
            .init(name:"select", value:"publication_id:attributes->>publication_id,page_number:attributes->>page_number,category"),
            .init(name:"attributes->>publication_id", value:ids), .init(name:"brand_name",value:match),
            .init(name:"order", value:"id"), limit])
        let results = await (text,tags,pieces)
        try Task.checkCancellation()
        return collect(shelf:books, text:results.0, tags:results.1, pieces:results.2)
    }

    static func collect(shelf:[Issue], text:[[String:Any]]?, tags:[[String:Any]]?, pieces:[[String:Any]]?) -> Archive {
        let byID = Dictionary(shelf.map { ($0.id,$0) }, uniquingKeysWith: { first,_ in first })
        let bySlug = Dictionary(shelf.map { ($0.slug,$0) }, uniquingKeysWith: { first,_ in first })
        var partial = [text,tags,pieces].contains { $0 == nil || ($0?.count ?? 0) >= 500 }
        var matches: [String:Appearance] = [:]
        for (source,rows) in [text,tags,pieces].enumerated() {
            for row in rows ?? [] {
                guard let issue = byID[row["publication_id"] as? String ?? ""] ?? bySlug[row["slug"] as? String ?? ""],
                      let page = row["page_number"] as? Int ?? Int(row["page_number"] as? String ?? ""),
                      page > 0, page <= issue.pageCount else { partial = true; continue }
                let key = "\(issue.slug).\(page)"
                let old = matches[key]
                var placements = old?.placements ?? []
                if source == 1, let brand = row["brand"] as? String {
                    placements.insert(.init(publicationID:issue.id,brand:normalized(brand),ad:row["is_ad"] as? Bool))
                }
                matches[key] = Appearance(issue:issue, page:page, inPrint:source == 0 || old?.inPrint == true,
                                          indexed:source == 1 || old?.indexed == true,
                                          caption:old?.caption ?? (row["category"] as? String),placements:placements)
            }
        }
        return groupPages(Array(matches.values),incomplete:partial)
    }

    fileprivate static func groupPages(_ matches:[Appearance],incomplete:Bool = false) -> Archive {
        // Keep separate covers. Repeated interior pages across cover
        // variants count once. Prefer the copy carrying the printed words.
        let grouped = Dictionary(grouping:matches) { hit in
            hit.page == 1 ? hit.id : "\(hit.issue.storyCanon):\(hit.page)"
        }
        let pages = grouped.values.compactMap { group -> Appearance? in
            var hit = group.sorted {
                if $0.inPrint != $1.inPrint { return $0.inPrint }
                if ($0.caption != nil) != ($1.caption != nil) { return $0.caption != nil }
                if $0.indexed != $1.indexed { return $0.indexed }
                return $0.id < $1.id
            }.first
            hit?.placements = Set(group.flatMap(\.placements))
            hit?.printedFiles = Set(group.filter(\.inPrint).map(\.issue.id))
            hit?.indexed = group.contains(where: \.indexed)
            return hit
        }.sorted {
            if $0.issue.date != $1.issue.date { return ($0.issue.date ?? "") > ($1.issue.date ?? "") }
            if $0.issue.storyCanon != $1.issue.storyCanon { return $0.issue.storyCanon < $1.issue.storyCanon }
            if $0.page != $1.page { return $0.page < $1.page }
            return $0.id < $1.id
        }
        return Archive(pages:pages,incomplete:incomplete)
    }
}

extension MagazineService {
    static func canCompare(_ credit:GarmentCredit) -> Bool {
        guard !credit.imageOnly, let brand = credit.brand, let product = credit.product,
              normalized(product).split(separator:" ").count >= 2 else { return false }
        return printPattern(brand) != nil && printPattern(product) != nil
    }

    /// The same credit can occur in two editions. Wording alone never
    /// identifies a physical sample, or even a specific runway look.
    static func otherCredits(_ credit:GarmentCredit,in issue:Issue) async throws -> Archive {
        guard canCompare(credit), let maker = printPattern(credit.brand ?? ""),
              let item = printPattern(credit.product ?? "") else { return Archive() }
        let books = try await issues().filter { $0.storyCanon != issue.storyCanon }
        guard !books.isEmpty else { return Archive() }
        let rows = try await restGET("garments",timeout:8,query:[
            .init(name:"select",value:"publication_id:attributes->>publication_id,page_number:attributes->>page_number,category"),
            .init(name:"attributes->>publication_id",value:"in.(\(books.map(\.id).joined(separator:",")))"),
            .init(name:"brand_name",value:"imatch.^" + maker + "$"),
            .init(name:"product_name",value:"imatch.^" + item + "$"),
            .init(name:"order",value:"id"),.init(name:"limit",value:"500")])
        return collect(shelf:books,text:[],tags:[],pieces:rows)
    }
}

extension MagazineService {
    /// Public page pointers only. Live results replace them, even for zero
    /// matches. A missing term here never means the live archive is empty.
    struct BrandIndex: Decodable {
        let date:String
        let books:[Issue]
        let printed,indexed:[String:[String:[Int]]]

        static let bundled:Self? = {
            guard let url = Bundle.main.url(forResource:"BrandPages",withExtension:"json",subdirectory:"GuideFolio"),
                  let bytes = try? Data(contentsOf:url) else { return nil }
            return try? JSONDecoder().decode(Self.self,from:bytes)
        }()

        func find(_ term:String,allowed:[Issue]?) -> Archive? {
            let name = normalized(term)
            guard indexed[name] != nil else { return nil }
            let eligible = (allowed ?? books).filter { book in
                ownedPublishers.contains(book.publisher) &&
                    books.contains { $0.id == book.id && $0.slug == book.slug }
            }
            let copies = Dictionary(eligible.map { ($0.slug,$0) },uniquingKeysWith:{ first,_ in first })
            var hits:[String:Appearance] = [:]
            for (inPrint,source) in [(true,printed[name]),(false,indexed[name])] {
                for (slug,pages) in source ?? [:] {
                    guard let book = copies[slug] else { continue }
                    for page in pages where page > 0 && page <= book.pageCount {
                        let key = slug + "." + String(page)
                        let prior = hits[key]
                        hits[key] = Appearance(issue:book,page:page,inPrint:inPrint || prior?.inPrint == true,
                                               indexed:!inPrint,caption:nil)
                    }
                }
            }
            guard !hits.isEmpty else { return nil }
            var result = groupPages(Array(hits.values))
            result.savedOn = date
            return result
        }
    }
}

extension MagazineService.Archive {
    func preferComplete(_ saved:Self?) -> Self {
        guard incomplete, let saved else { return self }
        // A failed source can still leave live matches absent from the snapshot.
        var result = MagazineService.groupPages(pages + saved.pages,incomplete:true)
        result.savedOn = saved.savedOn
        return result
    }
}
